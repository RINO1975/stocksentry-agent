// Deploy + demo StockSentry Agent on Base Sepolia (testnet only, mock assets).
// Reads the Nilly wallet key from ~/workspace/tools/nilly-wallet/key.json inside
// this script only; the key is never printed.
const fs = require("fs");
const path = require("path");
const solc = require("solc");
const { ethers } = require("ethers");

const RPCS = ["https://sepolia.base.org", "https://base-sepolia-rpc.publicnode.com", "https://base-sepolia.gateway.tenderly.co"];
const EXPECTED = "0x17df27dA2D4EAE24Cb929bdf5DE87ff23d1C2B12";

function compile() {
  const src = fs.readFileSync(path.join(__dirname, "..", "contracts", "StockSentry.sol"), "utf8");
  const input = {
    language: "Solidity",
    sources: { "StockSentry.sol": { content: src } },
    settings: { optimizer: { enabled: true, runs: 200 }, outputSelection: { "*": { "*": ["abi", "evm.bytecode.object"] } } },
  };
  const out = JSON.parse(solc.compile(JSON.stringify(input)));
  const errors = (out.errors || []).filter((e) => e.severity === "error");
  if (errors.length) throw new Error(errors.map((e) => e.formattedMessage).join("\n"));
  return out.contracts["StockSentry.sol"];
}

async function main() {
  const keyJson = JSON.parse(fs.readFileSync(path.join(process.env.HOME, "workspace/tools/nilly-wallet/key.json"), "utf8"));
  const pk = keyJson.privateKey || keyJson.private_key || keyJson.key;
  if (!pk) throw new Error("key field not found");

  let provider, wallet;
  for (const rpc of RPCS) {
    try {
      provider = new ethers.JsonRpcProvider(rpc, 84532);
      wallet = new ethers.Wallet(pk, provider);
      const bal = await provider.getBalance(wallet.address);
      console.log("RPC", rpc, "wallet", wallet.address, "balance", ethers.formatEther(bal), "ETH");
      break;
    } catch (e) { console.log("RPC failed", rpc, e.message); }
  }
  if (!wallet) throw new Error("all RPCs failed");
  if (wallet.address.toLowerCase() !== EXPECTED.toLowerCase()) throw new Error("wallet mismatch: " + wallet.address);

  const C = compile();
  const result = { network: "Base Sepolia", chainId: 84532, deployer: wallet.address, contracts: {}, txs: {} };

  async function deploy(name, contractName, args) {
    const f = new ethers.ContractFactory(C[contractName].abi, C[contractName].evm.bytecode.object, wallet);
    const est = await f.getDeployTransaction(...args).then((tx) => provider.estimateGas({ ...tx, from: wallet.address }));
    console.log("deploy", name, "est gas", est.toString());
    const c = await f.deploy(...args);
    const rc = await c.deploymentTransaction().wait();
    const addr = await c.getAddress();
    console.log(name, addr, "tx", rc.hash, "block", rc.blockNumber, "status", rc.status);
    if (rc.status !== 1) throw new Error("deploy failed " + name);
    result.contracts[name] = addr;
    result.txs["deploy_" + name] = rc.hash;
    return c;
  }
  async function send(label, txPromise) {
    const tx = await txPromise;
    const rc = await tx.wait();
    console.log(label, "tx", rc.hash, "block", rc.blockNumber, "status", rc.status);
    if (rc.status !== 1) throw new Error("tx failed " + label);
    result.txs[label] = rc.hash;
    return rc;
  }

  const usd = await deploy("MockUSD", "MockERC20", ["Mock USD (testnet)", "mUSD"]);
  const aapl = await deploy("tAAPL", "MockERC20", ["Mock Apple Stock (testnet)", "tAAPL"]);
  const nvda = await deploy("tNVDA", "MockERC20", ["Mock NVIDIA Stock (testnet)", "tNVDA"]);
  const tsla = await deploy("tTSLA", "MockERC20", ["Mock Tesla Stock (testnet)", "tTSLA"]);
  const oracle = await deploy("MockStockOracle", "MockStockOracle", []);
  const stocks = [await aapl.getAddress(), await nvda.getAddress(), await tsla.getAddress()];
  const vault = await deploy("AgentVault", "AgentVault", [await usd.getAddress(), await oracle.getAddress(), stocks]);
  const vaultAddr = await vault.getAddress();
  const E18 = (n) => ethers.parseEther(String(n));
  const P8 = (n) => BigInt(Math.round(n * 1e8));

  // Inventory + approvals for mock settlement, then user deposit.
  await send("mint_mUSD_inventory", usd.mint(wallet.address, E18(10000000)));
  for (const [label, t] of [["tAAPL", aapl], ["tNVDA", nvda], ["tTSLA", tsla]]) {
    await send("mint_" + label, t.mint(wallet.address, E18(1000000)));
    await send("approve_" + label, t.approve(vaultAddr, ethers.MaxUint256));
  }
  await send("approve_mUSD", usd.approve(vaultAddr, ethers.MaxUint256));

  // Initial oracle prices (USD): AAPL 250, NVDA 180, TSLA 340
  await send("price_init_tAAPL", oracle.setPrice(stocks[0], P8(250)));
  await send("price_init_tNVDA", oracle.setPrice(stocks[1], P8(180)));
  await send("price_init_tTSLA", oracle.setPrice(stocks[2], P8(340)));

  await send("deposit_100k_mUSD", vault.deposit(E18(100000)));

  // Round 1: NVDA +10%, AAPL +4.8%, TSLA -5%  -> agent tilts NVDA/AAPL (capped 50%)
  await send("price_r1_tAAPL", oracle.setPrice(stocks[0], P8(262)));
  await send("price_r1_tNVDA", oracle.setPrice(stocks[1], P8(198)));
  await send("price_r1_tTSLA", oracle.setPrice(stocks[2], P8(323)));
  await send("rebalance_1", vault.rebalance());

  // Round 2: TSLA +9.9%, AAPL +5.0%, NVDA -4.0% -> agent rotates into TSLA/AAPL
  await send("price_r2_tAAPL", oracle.setPrice(stocks[0], P8(275)));
  await send("price_r2_tNVDA", oracle.setPrice(stocks[1], P8(190)));
  await send("price_r2_tTSLA", oracle.setPrice(stocks[2], P8(355)));
  await send("rebalance_2", vault.rebalance());

  // Final state
  const [tokens, balances] = await vault.holdings();
  result.finalState = {
    portfolioValueUSD: ethers.formatEther(await vault.portfolioValue()),
    idleMUSD: ethers.formatEther(await usd.balanceOf(vaultAddr)),
    holdings: tokens.map((t, i) => ({ token: t, balance: ethers.formatEther(balances[i]) })),
    prices: {},
    decisions: [],
    paused: await vault.paused(),
    peakValueUSD: ethers.formatEther(await vault.peakValue()),
  };
  for (const [i, label] of ["tAAPL", "tNVDA", "tTSLA"].entries()) {
    result.finalState.prices[label] = Number(await oracle.priceOf(stocks[i])) / 1e8;
  }
  const dc = Number(await vault.decisionCount());
  for (let i = 0; i < dc; i++) {
    const d = await vault.getDecision(i);
    result.finalState.decisions.push({
      id: i, timestamp: Number(d[0]), portfolioValueUSD: ethers.formatEther(d[1]),
      weightsBps: d[2].map(Number), momentumBps: d[3].map(Number), reasonCode: Number(d[4]),
    });
  }
  result.abis = { MockERC20: C.MockERC20.abi, MockStockOracle: C.MockStockOracle.abi, AgentVault: C.AgentVault.abi };
  fs.writeFileSync(path.join(__dirname, "..", "deployment.json"), JSON.stringify(result, null, 2));
  console.log(JSON.stringify(result.finalState, null, 2));
  console.log("saved deployment.json");
}
main().catch((e) => { console.error("FAILED:", e.message); process.exit(1); });
