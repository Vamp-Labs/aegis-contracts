# Aegis Sentinel

**Autonomous On-Chain Insurance Agent** — monitor DeFi positions 24/7 and autonomously migrate capital to safe havens before exploits, liquidity crises, or de-peg events cause irreversible losses.

---

## Architecture

```mermaid
graph TD
    User["👤 User"] -- "registerPosition()" --> AS
    CL["⛓ Chainlink Automation"] -- "checkUpkeep()" --> AS
    CL -- "performUpkeep()" --> AS
    AS["AegisSentinel\n(Core Contract)"] -- "evaluateRisk()" --> RO
    AS -- "isApprovedVault()" --> SHR
    AS -- "redeem()" --> SV["Source Vault\n(ERC-4626)"]
    AS -- "deposit()" --> SHV["Safe Haven Vault\n(ERC-4626)"]
    RO["RiskOracle\n(Consensus Engine)"] -- "latestRoundData()" --> CF["Chainlink\nPrice Feed"]
    FO["🛡 Forta / Hypernative\nOracle Bots"] -- "submitSignal()" --> RO
    SHR["SafeHavenRegistry\n(Approved Vaults)"]
```

### Protection Flow

1. **Register** — user calls `registerPosition()` with source vault, safe haven vault, shares, and risk config. Approves Sentinel to redeem shares.
2. **Monitor** — Chainlink nodes call `checkUpkeep()` each block. Sentinel evaluates each position's risk trigger against RiskOracle.
3. **Migrate** — When risk is confirmed, `performUpkeep()` executes an atomic: `redeem → fee deduction → deposit`. New shares go directly to the user.

---

## Contracts

| Contract | Size | Description |
|---|---|---|
| `AegisSentinel` | 9,372 bytes | Core position manager + Chainlink Automation integration |
| `RiskOracle` | 5,652 bytes | Multi-source consensus, circuit breaker, Chainlink price staleness |
| `SafeHavenRegistry` | 4,638 bytes | Curated list of approved ERC-4626 safe haven vaults |

---

## Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation) ≥ v1.0
- Git
- (Optional) Alchemy or Infura account for Sepolia RPC

---

## Quick Start

```bash
# 1. Clone
git clone <repo-url>
cd aegis_contract

# 2. Install dependencies
forge install

# 3. Copy env template
cp .env.example .env
# Edit .env — set PRIVATE_KEY, SEPOLIA_RPC_URL, ETHERSCAN_API_KEY, etc.

# 4. Build
forge build

# 5. Run all tests (83 unit + 10 integration = 93 total)
forge test -v
```

---

## Running Tests

```bash
# All tests
"C:\Program Files\Git\bin\bash.exe" --login -c "forge test -v"

# Unit tests only
forge test --match-path "test/unit/*" -v

# Integration tests only
forge test --match-path "test/integration/*" -vvv

# Specific contract tests
forge test --match-path "test/unit/RiskOracle.t.sol" -vv

# Gas report
forge test --gas-report

# Gas snapshot
forge snapshot
```

---

## Deployment

### Local (Anvil)

```bash
# Terminal 1 — start Anvil
anvil

# Terminal 2 — deploy sequentially
export ANVIL_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80

forge script script/DeployCoreInfrastructure.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --private-key $ANVIL_KEY \
  --broadcast

# Copy REGISTRY_ADDRESS from output, then:
export REGISTRY_ADDRESS=<output>

forge script script/DeployRiskOracle.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --private-key $ANVIL_KEY \
  --broadcast

# Copy RISK_ORACLE_ADDRESS from output, then:
export RISK_ORACLE_ADDRESS=<output>

forge script script/DeployAegisSentinel.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --private-key $ANVIL_KEY \
  --broadcast
```

### Sepolia Testnet

```bash
source .env

forge script script/DeployCoreInfrastructure.s.sol \
  --rpc-url $SEPOLIA_RPC_URL \
  --private-key $PRIVATE_KEY \
  --broadcast \
  --verify

export REGISTRY_ADDRESS=<output>

forge script script/DeployRiskOracle.s.sol \
  --rpc-url $SEPOLIA_RPC_URL \
  --private-key $PRIVATE_KEY \
  --broadcast \
  --verify

export RISK_ORACLE_ADDRESS=<output>

forge script script/DeployAegisSentinel.s.sol \
  --rpc-url $SEPOLIA_RPC_URL \
  --private-key $PRIVATE_KEY \
  --broadcast \
  --verify
```

---

## Security

| Mechanism | Details |
|---|---|
| **Role-based access** | `AccessControl` — `DEFAULT_ADMIN_ROLE`, `SENTINEL_ADMIN_ROLE`, `GUARDIAN_ROLE` |
| **Reentrancy protection** | `ReentrancyGuardTransient` (EIP-1153) on all state-changing external functions |
| **Circuit breaker** | Auto-trips when CRITICAL oracle signals exceed threshold in rolling window |
| **Signal TTL** | Oracle signals expire after configurable TTL (default 1 hour) |
| **Slippage guard** | `minAmountOut` on every migration — reverts if safe haven vault returns fewer assets |
| **Fee ceiling** | Protocol fee capped at 5% (`MAX_FEE_BPS = 500`) |
| **Emergency pause** | Guardian can pause all new positions and automation |
| **Emergency migrate** | Guardian can force-migrate any position bypassing oracle check |

---

## Project Structure

```
src/
├── core/
│   ├── AegisSentinel.sol       # Main contract
│   ├── RiskOracle.sol          # Oracle consensus + circuit breaker
│   └── SafeHavenRegistry.sol   # ERC-4626 vault whitelist
├── interfaces/
│   ├── ISentinel.sol
│   ├── IRiskOracle.sol
│   └── ISafeHavenRegistry.sol
├── libraries/
│   ├── DataTypes.sol           # Shared structs & enums
│   ├── Errors.sol              # Custom errors
│   └── Events.sol              # Protocol-wide events
└── mocks/                      # Test helpers (not deployed to mainnet)

script/
├── HelperConfig.s.sol          # Network config (Anvil / Sepolia)
├── DeployCoreInfrastructure.s.sol
├── DeployRiskOracle.s.sol
└── DeployAegisSentinel.s.sol

test/
├── unit/                       # 83 unit tests
│   ├── DataTypes.t.sol
│   ├── SafeHavenRegistry.t.sol
│   ├── RiskOracle.t.sol
│   └── AegisSentinel.t.sol
└── integration/                # 10 integration tests
    └── AegisSentinel.integration.t.sol
```

---

## License

MIT
