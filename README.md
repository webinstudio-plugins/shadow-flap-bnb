# ShadowFlap — Blind Commit-Reveal Fair Launch & Stealth Tax-Claim Vault for Flap Pool Launch

> **BNB Privacy Hackathon · Flap Track ($5,000 USD — Direct Launch `pl-v1`)**  
> Built natively on the immutable Flap Pool Launch interfaces (`src/flap/`), verified **10/10 PASS** on live **BNB Smart Chain Mainnet (Chain 56)** and **BNB Testnet (Chain 97)** forks against the deployed Direct Launch Portal `0x000042108465206185A077Edc3F3fd2b49060000` with nothing mocked.

- **Live Studio Demo:** https://shadow-flap-bnb.pages.dev
- **Flap Direct Launch Portal (BSC 56 & 97):** `0x000042108465206185A077Edc3F3fd2b49060000`
- **Factory Spec Version:** `pl-v1` (Beacon-Upgradeable · Guardian-Gated)

---

## The Problem: Public Presale & Dividend Surveillance on BNB Chain

Standard crowd-funded token launches leak every participant's funding wallet, deposit size, token allocation, and ongoing tax-dividend claims on BscScan:
- MEV snipers & copy-traders track whale deposits before the V2 liquidity pool is even seeded.
- Claiming launch tokens or trading-tax dividends forces contributors to link their original funding wallet permanently to their post-launch trading wallets.

## The Solution: 3-Phase Privacy Architecture (`SealedCrowdLauncher` + `StealthClaimVault`)

| Contract (`src/shadow-flap/`) | Flap Base | Privacy & Security Guarantee |
|---|---|---|
| `SealedCrowdLauncher.sol` | `LauncherBase`, `IStrategy` | Phase 1 blind `commit(bytes32)` hides `stealthSigner` & `salt` behind `keccak256("SHADOWFLAP_COMMIT_V1", chainId, launcher, stealthSigner, salt, amount)`. Phase 2 permissionless relayed `reveal()` auto-seeds Flap V2 pool via `launchTaxTokenV2()`. Phase 3 front-run-proof EIP-712 `claimToStealth()` sends 50% reserved tokens to any fresh 0-history stealth address. Includes anti-griefing `finalizeLaunchAfterRevealDeadline()` + unrevealed `refund()`. |
| `SealedCrowdLauncherFactory.sol` | `LauncherFactoryBase` | Deterministic ERC1967 Beacon Proxy deployment (`LibClone`), strict parameter bounds, Guardian-only Beacon upgrade, complete `launcherDataSchema()`. |
| `StealthClaimVault.sol` | `DirectLaunchVaultBase` | Receives 80% of live PancakeSwap V2 trading tax in native BNB (`receive()` balance-delta accounting, immune to reentrancy & double-counting). Supports **gasless relayed EIP-712 `claimToStealth()`** with configurable relayer tip (`0–500 bps`) so brand-new 0-BNB stealth wallets can pull ongoing tax revenue with zero funding link! |
| `StealthClaimVaultFactory.sol` | `DirectLaunchVaultFactoryBase` | Paired `pl-v1` Vault Factory (`onlyHub`, `onlyGuardian` Beacon upgrade, rejects stranger launchers via `IPortal.getLauncher()`, native BNB quote + 8000 bps VAULT slot policy enforcement). |

---

## Live BNB Chain & BNB Testnet Fork Verification (`10/10 PASS`)

Every test forks the real deployed Flap Portal `0x000042108465206185A077Edc3F3fd2b49060000`, executes real PancakeSwap V2 swaps (`_generateTaxAndDispatch`), and verifies all 9 Flap pre-audit checks plus front-run & replay attack reverts:

```bash
export BSC_RPC_URL="https://bsc-rpc.publicnode.com"
export BSC_TESTNET_RPC_URL="https://bsc-testnet-rpc.publicnode.com"
forge test --match-path "test/shadow-flap/*.fork.t.sol" -vv
```

| Suite | Network | Result | Covered Scenarios |
|---|---|---|---|
| `ShadowFlapBSCForkTest` | BNB Chain Mainnet (`56`) | **5/5 PASS** | Full blind commit → relayed reveal → live V2 launch → real DEX tax → attacker front-run & replay reject → gasless stealth token & BNB claims; anti-griefing partial reveal + refund; stranger launcher rejection + Guardian Beacon upgrades; missed-target full refund; direct non-Hub `newVault`/`initializeDistribution` reverts + invalid config reject + spurious `sync()` idempotency + live proxy state survival & post-upgrade payout across Guardian Beacon upgrade |
| `ShadowFlapBSCTestForkTest` | BNB Testnet (`97`) | **5/5 PASS** | Full mirror of all 5 end-to-end scenarios against live BSC Testnet Direct Launch Portal |

---

## Interactive Web Workbench (`web/`)

- **Live `0x7777` CREATE2 Vanity Salt Miner:** Mines genuine Flap Direct Launch salts in-browser against EIP-1167 `ClonesUpgradeable` bytecode + `0x7777c57ff7dc441c1715b2e36fa581c48B782222`.
- **Blind Commit Builder:** Exact `viem` byte-for-byte mirror of Solidity `SealedCrowdLauncher.computeCommitment()`.
- **EIP-712 Stealth Claim & MEV Front-Run Lab:** Signs real `StealthTokenClaim` and `StealthRevenueClaim` typed data and proves attacker recipient substitution fails ECDSA recovery.
- **Live Dual-Chain Flap Portal Telemetry:** Reads live `version()`, `SALT_LOCK_FEE()`, `featureFlags()`, block height, and gas from `0x000042108465206185A077Edc3F3fd2b49060000` on both Chain `56` and Chain `97`.

```bash
cd web
npm install
npm test        # 4/4 Vitest cryptographic mirror tests
npm run build   # Strict TypeScript + Vite production build
```

## License

MIT
