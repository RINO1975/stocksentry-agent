#!/usr/bin/env python3
"""Render StockSentry demo video frames (1280x720) with PIL, real on-chain data."""
import json, os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.join(os.path.dirname(__file__), "..")
dep = json.load(open(os.path.join(ROOT, "deployment.json")))
OUT = os.path.join(ROOT, "video_frames")
os.makedirs(OUT, exist_ok=True)
W, H = 1280, 720
BG, CARD, LINE, TXT, MUT, ACC, GRN, RED = "#0a0e17", "#121a2b", "#1f2b44", "#e8eefc", "#8fa3c8", "#4f8cff", "#2fd68f", "#ff6b7a"
def font(sz, bold=False):
    for p in ["/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
              "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"]:
        if os.path.exists(p): return ImageFont.truetype(p, sz)
    return ImageFont.load_default()

def scene(title, lines, accent=ACC):
    img = Image.new("RGB", (W, H), BG); d = ImageDraw.Draw(img)
    d.rectangle([0, 0, W, 10], fill=accent)
    d.text((70, 60), "StockSentry Agent", font=font(30, True), fill=MUT)
    d.text((70, 110), title, font=font(52, True), fill=TXT)
    y = 210
    for text, size, color, bold in lines:
        d.text((70, y), text, font=font(size, bold), fill=color); y += size + 26
    d.text((70, H - 60), "Base Sepolia testnet · mock assets only · not securities · not for US users", font=font(22), fill=MUT)
    return img

C = dep["contracts"]; T = dep["txs"]; F = dep["finalState"]
scenes = [
    scene("An agent that manages", [("a tokenized-stock portfolio on Base", 44, ACC, True),
        ("Momentum-weighted allocation across mock stocks", 30, TXT, False),
        ("Hard guardrails. Every decision logged on-chain.", 30, TXT, False)], ACC),
    scene("Deployed on Base Sepolia", [
        (f"AgentVault  {C['AgentVault']}", 25, TXT, False),
        (f"Oracle      {C['MockStockOracle']}", 25, TXT, False),
        (f"mUSD {C['MockUSD'][:18]}…   tAAPL {C['tAAPL'][:18]}…", 25, MUT, False),
        (f"tNVDA {C['tNVDA'][:18]}…   tTSLA {C['tTSLA'][:18]}…", 25, MUT, False),
        ("Deposit: 100,000 mUSD into the vault", 30, GRN, True)], GRN),
    scene("Round 1 — momentum shifts", [
        ("tNVDA +10.0%    tAAPL +4.8%    tTSLA −5.0%", 34, TXT, True),
        ("Agent rebalances:  tNVDA 50% (cap) · tAAPL 32.4% · cash 17.6%", 29, ACC, False),
        ("Guardrail caps any single asset at 50%", 29, MUT, False),
        (f"tx {T['rebalance_1'][:42]}…", 23, MUT, False)], ACC),
    scene("Round 2 — agent rotates", [
        ("tTSLA +9.9%    tAAPL +5.0%    tNVDA −4.0%", 34, TXT, True),
        ("Agent sells tNVDA, rotates:  tTSLA 50% · tAAPL 33.4%", 29, ACC, False),
        ("Decision + weights + momentum stored on-chain", 29, MUT, False),
        (f"tx {T['rebalance_2'][:42]}…", 23, MUT, False)], ACC),
    scene("Portfolio after 2 decisions", [
        (f"Value  ${float(F['portfolioValueUSD']):,.2f}   (started $100,000 mock)", 36, TXT, True),
        ("120.85 tAAPL @ $275 · 140.27 tTSLA @ $355 · 0 tNVDA", 29, TXT, False),
        (f"Idle mUSD ${float(F['idleMUSD']):,.2f} · drawdown guardrail ACTIVE", 29, GRN, False),
        ("Pause triggers automatically beyond −20% from peak", 29, MUT, False)], GRN),
    scene("Built for Stocks Maxxing", [
        ("Agentic Stock Finance track · Base Sepolia", 32, ACC, True),
        ("github.com/RINO1975/stocksentry-agent", 30, TXT, False),
        ("Contracts · deploy script · live dashboard · decision log", 28, MUT, False),
        ("Testnet-only. Mock assets. No real securities.", 28, MUT, False)], ACC),
]
for i, img in enumerate(scenes):
    img.save(os.path.join(OUT, f"frame{i}.png"))
print("frames:", len(scenes))
