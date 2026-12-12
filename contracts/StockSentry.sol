// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title StockSentry Agent — agentic tokenized-stock portfolio on Base Sepolia (TESTNET ONLY)
/// @notice All assets are MOCK testnet tokens. They are not securities, carry no rights
///         in any public company, and have no monetary value. Not for US users.
///         Built for the Base Stocks Maxxing Season (Agentic Stock Finance track).

contract MockERC20 {
    string public name;
    string public symbol;
    uint8 public constant decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    address public owner;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner_, address indexed spender, uint256 value);

    constructor(string memory name_, string memory symbol_) {
        name = name_;
        symbol = symbol_;
        owner = msg.sender;
    }

    function mint(address to, uint256 amount) external {
        require(msg.sender == owner, "only owner");
        totalSupply += amount;
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _move(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "allowance");
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        _move(from, to, amount);
        return true;
    }

    function _move(address from, address to, uint256 amount) internal {
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
    }
}

/// @notice Mock price oracle. Prices are USD with 8 decimals, set by owner for demo purposes.
contract MockStockOracle {
    address public owner;
    struct Quote { uint256 price; uint256 prevPrice; uint256 updatedAt; }
    mapping(address => Quote) public quotes;

    event PriceUpdated(address indexed token, uint256 oldPrice, uint256 newPrice, int256 momentumBps);

    constructor() { owner = msg.sender; }

    function setPrice(address token, uint256 price) external {
        require(msg.sender == owner, "only owner");
        require(price > 0, "price=0");
        Quote storage q = quotes[token];
        uint256 old = q.price;
        q.prevPrice = old;
        q.price = price;
        q.updatedAt = block.timestamp;
        emit PriceUpdated(token, old, price, momentumBps(token));
    }

    function priceOf(address token) external view returns (uint256) {
        return quotes[token].price;
    }

    /// @return momentum in basis points vs previous quote (0 if no previous quote)
    function momentumBps(address token) public view returns (int256) {
        Quote memory q = quotes[token];
        if (q.prevPrice == 0 || q.price == 0) return 0;
        return (int256(q.price) - int256(q.prevPrice)) * 10000 / int256(q.prevPrice);
    }
}

/// @notice Agent-managed vault. The agent rebalances MockUSD into mock stocks by
///         momentum, under hard guardrails, and logs every decision on-chain.
contract AgentVault {
    MockERC20 public immutable usd;
    MockStockOracle public immutable oracle;
    address public owner;
    address public agent;

    address[] public stocks;
    mapping(address => bool) public isStock;

    // Guardrails
    uint256 public maxAllocationBps = 5000;   // max 50% of portfolio in one asset
    uint256 public maxDrawdownBps = 2000;     // pause if value falls >20% from peak
    uint256 public peakValue;                 // USD, 18 decimals
    bool public paused;

    struct Decision {
        uint256 timestamp;
        uint256 portfolioValue;      // USD 18dp after rebalance
        uint16[] weightsBps;         // target weight per stock, aligned with stocks[]
        int256[] momentumBps;        // momentum observed per stock
        uint8 reasonCode;            // 1=momentum tilt, 2=defensive (all momentum <= 0)
    }
    Decision[] public decisions;

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Rebalanced(uint256 indexed decisionId, uint256 portfolioValue, uint8 reasonCode);
    event Paused(uint256 value, uint256 peak);
    event Unpaused();
    event AgentUpdated(address agent);

    modifier onlyOwner() { require(msg.sender == owner, "only owner"); _; }
    modifier onlyAgent() { require(msg.sender == agent, "only agent"); _; }

    constructor(MockERC20 usd_, MockStockOracle oracle_, address[] memory stocks_) {
        usd = usd_;
        oracle = oracle_;
        owner = msg.sender;
        agent = msg.sender;
        for (uint256 i = 0; i < stocks_.length; i++) {
            stocks.push(stocks_[i]);
            isStock[stocks_[i]] = true;
        }
    }

    function setAgent(address agent_) external onlyOwner {
        agent = agent_;
        emit AgentUpdated(agent_);
    }

    function setGuardrails(uint256 maxAllocBps, uint256 maxDdBps) external onlyOwner {
        require(maxAllocBps <= 10000 && maxDdBps <= 10000, "bps");
        maxAllocationBps = maxAllocBps;
        maxDrawdownBps = maxDdBps;
    }

    function unpause() external onlyOwner {
        paused = false;
        peakValue = portfolioValue();
        emit Unpaused();
    }

    function deposit(uint256 amount) external {
        require(amount > 0, "amount=0");
        require(usd.transferFrom(msg.sender, address(this), amount), "transfer");
        emit Deposited(msg.sender, amount);
    }

    /// @notice Owner can withdraw idle MockUSD (demo simplification; no share accounting).
    function withdrawUsd(uint256 amount) external onlyOwner {
        require(usd.transfer(msg.sender, amount), "transfer");
        emit Withdrawn(msg.sender, amount);
    }

    function stockCount() external view returns (uint256) { return stocks.length; }
    function decisionCount() external view returns (uint256) { return decisions.length; }

    function holdings() external view returns (address[] memory tokens, uint256[] memory balances) {
        tokens = stocks;
        balances = new uint256[](stocks.length);
        for (uint256 i = 0; i < stocks.length; i++) {
            balances[i] = MockERC20(stocks[i]).balanceOf(address(this));
        }
    }

    /// @notice Portfolio value in USD (18dp): idle MockUSD + stock balances marked at oracle prices.
    function portfolioValue() public view returns (uint256 value) {
        value = usd.balanceOf(address(this));
        for (uint256 i = 0; i < stocks.length; i++) {
            uint256 bal = MockERC20(stocks[i]).balanceOf(address(this));
            uint256 price = oracle.priceOf(stocks[i]); // 8dp
            value += bal * price / 1e8;
        }
    }

    /// @notice Agent rebalance: sell all stock positions back to MockUSD at oracle prices
    ///         (mock settlement against vault inventory minted for demo), then buy target
    ///         weights proportional to positive momentum, capped per asset.
    function rebalance() external onlyAgent {
        require(!paused, "paused: drawdown guardrail");
        uint256 n = stocks.length;
        int256[] memory mom = new int256[](n);
        uint256 totalPositive = 0;
        for (uint256 i = 0; i < n; i++) {
            mom[i] = oracle.momentumBps(stocks[i]);
            if (mom[i] > 0) totalPositive += uint256(mom[i]);
        }

        uint8 reason = totalPositive > 0 ? 1 : 2;
        uint16[] memory weights = new uint16[](n);
        if (totalPositive > 0) {
            for (uint256 i = 0; i < n; i++) {
                if (mom[i] > 0) {
                    uint256 w = uint256(mom[i]) * 10000 / totalPositive;
                    if (w > maxAllocationBps) w = maxAllocationBps; // guardrail cap
                    weights[i] = uint16(w);
                }
            }
        }
        // reason 2 (defensive): all weights 0, stay in MockUSD.

        // 1) Liquidate existing stock positions into MockUSD at oracle price.
        for (uint256 i = 0; i < n; i++) {
            uint256 bal = MockERC20(stocks[i]).balanceOf(address(this));
            if (bal > 0) {
                uint256 proceeds = bal * oracle.priceOf(stocks[i]) / 1e8;
                require(MockERC20(stocks[i]).transfer(owner, bal), "sell");
                require(usd.transferFrom(owner, address(this), proceeds), "settle sell");
            }
        }

        // 2) Buy target weights with idle MockUSD.
        uint256 cash = usd.balanceOf(address(this));
        for (uint256 i = 0; i < n; i++) {
            if (weights[i] == 0) continue;
            uint256 spend = cash * weights[i] / 10000;
            uint256 price = oracle.priceOf(stocks[i]);
            if (spend == 0 || price == 0) continue;
            uint256 shares = spend * 1e8 / price;
            require(usd.transfer(owner, spend), "pay");
            require(MockERC20(stocks[i]).transferFrom(owner, address(this), shares), "buy");
        }

        uint256 value = portfolioValue();
        if (value > peakValue) peakValue = value;

        Decision storage d = decisions.push();
        d.timestamp = block.timestamp;
        d.portfolioValue = value;
        d.weightsBps = weights;
        d.momentumBps = mom;
        d.reasonCode = reason;
        emit Rebalanced(decisions.length - 1, value, reason);

        // Drawdown guardrail check after marking to market.
        if (peakValue > 0 && value < peakValue) {
            uint256 ddBps = (peakValue - value) * 10000 / peakValue;
            if (ddBps > maxDrawdownBps) {
                paused = true;
                emit Paused(value, peakValue);
            }
        }
    }

    function getDecision(uint256 id) external view returns (
        uint256 timestamp, uint256 value, uint16[] memory weightsBps,
        int256[] memory momentum, uint8 reasonCode
    ) {
        Decision storage d = decisions[id];
        return (d.timestamp, d.portfolioValue, d.weightsBps, d.momentumBps, d.reasonCode);
    }
}
