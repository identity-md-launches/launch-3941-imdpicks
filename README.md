# IMDPicks (IMDPICKS)

A fixed-supply ERC-20 token for a custom-token launch on Ethereum mainnet (chain id 1).

| Property        | Value                                                        |
| --------------- | ------------------------------------------------------------ |
| Solidity name   | `IMDPicks` (`src/IMDPicks.sol`)                              |
| `name()`        | `IMDPicks`                                                   |
| `symbol()`      | `IMDPICKS`                                                   |
| `decimals()`    | `18`                                                         |
| `totalSupply()` | `1000000000000000000000000000` (1,000,000,000 × 10^18)       |
| Minting         | Once, in the constructor, the whole supply to `msg.sender`   |
| Constructor     | No arguments                                                 |

## Behaviour

`IMDPicks` is OpenZeppelin's `ERC20` (v5.4.0) with one addition: the constructor mints
`TOTAL_SUPPLY` to the deployer. That is the entire contract.

- **Fixed supply.** `_mint` is called exactly once, in the constructor. There is no `mint`, no `burn`,
  no `burnFrom` and no other path that changes `totalSupply()`. A transfer to the zero address reverts
  (`ERC20InvalidReceiver`), so the supply cannot shrink through the token either.
- **Exact transfers.** No fee, tax, burn, reflection or rebase. Every `transfer` and `transferFrom`
  moves exactly the amount it names and returns `true`, or reverts.
- **No privileged role.** No owner, no roles, no pause, no blacklist, no freeze, no seizure, no
  upgrade path, no proxy. After deployment the deployer is an ordinary holder of whatever it has not yet
  paid out.
- **No external calls.** The runtime code contains no `CALL`, `STATICCALL`, `DELEGATECALL`,
  `CALLCODE`, `CREATE`, `CREATE2` or `SELFDESTRUCT`, so there is no reentrancy surface. The token has no
  `receive`/`fallback` and rejects ETH sent to it with a call.
- **Standard errors.** Failures revert with the ERC-6093 custom errors: `ERC20InsufficientBalance`,
  `ERC20InsufficientAllowance`, `ERC20InvalidReceiver`, `ERC20InvalidSpender`, `ERC20InvalidSender`,
  `ERC20InvalidApprover`.
- **Allowances.** `approve` overwrites the allowance. An allowance of `type(uint256).max` is treated as
  infinite and is not decreased by `transferFrom`.

Because every transfer is exact for every address, the launch flows (factory → distributor, factory →
pool manager, distributor → claimants, traders ↔ pool manager, factory → remainder recipient) need no
exemption list, and the token therefore takes none of the optional `$factory`, `$poolManager` or
`$launchNumber` constructor arguments.

## Layout

```
foundry.toml                         compiler and build configuration
src/IMDPicks.sol                     the token
test/IMDPicks.t.sol                  unit and fuzz tests
test/IMDPicks.invariant.t.sol        invariant tests (supply and balance conservation)
lib/forge-std/                       forge-std v1.9.7, vendored as ordinary files (test only)
lib/openzeppelin-contracts/          OpenZeppelin Contracts v5.4.0, only the files ERC20 needs
```

Dependencies are committed as plain files, not git submodules, so the project builds with no network.
Only the five OpenZeppelin files that `ERC20.sol` imports are vendored (`ERC20.sol`, `IERC20.sol`,
`IERC20Metadata.sol`, `Context.sol`, `draft-IERC6093.sol`), unmodified, with the upstream `LICENSE`
and `package.json` beside them.

## Build and test

```sh
forge build
forge test
forge fmt --check
```

`foundry.toml` pins `solc = "0.8.26"`, `evm_version = "cancun"`, the optimizer at 200 runs and
`bytecode_hash = "none"` (the launch compares deployed bytecode without the metadata hash). `ffi` and
filesystem access are not enabled. The tests read no environment variables, share no state, and pass in
any order and in parallel.

What the tests cover:

- **Success paths:** metadata; the supply constant; the whole supply minted to the deployer, with a single
  `Transfer(0x0, deployer, supply)` event; minting to `msg.sender` rather than `tx.origin` when a contract
  deploys the token with CREATE2 from the bare creation code; `transfer`, `approve`, `transferFrom`
  with their events; zero-amount and self transfers; the infinite allowance; the launch's 10% / 80% / 10%
  payout, a claim and a round trip through a pool-manager address, all arriving whole.
- **Failure paths:** transfer above balance, from an empty account, to the zero address; `transferFrom`
  with no allowance, above the allowance, above the balance, to the zero address; approving the zero
  spender; the deployer trying to pull tokens back from a holder; 24 common admin signatures (`mint`,
  `burn`, `burnFrom`, `pause`, `blacklist`, `transferOwnership`, `upgradeTo`, …) each reverting for the
  deployer, a holder and a stranger with balances untouched; ETH sent to the token; an unknown selector.
- **Bytecode:** a walk over the reachable runtime code asserting it has none of the call, create or
  self-destruct opcodes.
- **Fuzz:** conservation on `transfer` and `transferFrom`, the exact revert for over-balance and
  over-allowance amounts, and arbitrary calldata from arbitrary callers never changing the supply.
- **Invariants:** under random sequences of transfers, approvals and delegated transfers between a closed
  set of holders, `totalSupply()` stays 1,000,000,000 × 10^18, the holders' balances always sum to it,
  and the token contract itself holds nothing.

## Assumptions

- "The deployer" is `msg.sender` of the constructor. In this launch that is the launch factory, which
  then pays the whole supply out; deployed directly from a wallet, it is that wallet.
- The brief asks for a custom token and names no transfer rules, so none were added: no fee, burn, permit,
  votes or other extension. Holders who want gasless approvals go through a router such as Permit2.
- The token is not upgradeable and has nothing to configure, so a mistake in a transfer cannot be undone
  by anyone: tokens sent to a wrong address, or to the token contract itself, stay there.
- Standard ERC-20 allowance semantics apply, including the well-known approve race: a spender can front-run
  a change of a non-zero allowance. Wallets and integrations should set an allowance to the exact amount
  needed, or to zero before changing it.

## Deployment parameters

The token is deployed by the launch, not by this repository: there is no deploy script, nothing here
broadcasts a transaction or holds a key, and this repository contains no `launch.json` (the manifest
step writes it). The values that describe this token to that step are:

| Manifest field          | Value                              |
| ----------------------- | ---------------------------------- |
| kind                    | `custom_token`                     |
| token.contract          | `IMDPicks`                         |
| token.name              | `IMDPicks`                         |
| token.symbol            | `IMDPICKS`                         |
| token.decimals          | `18`                               |
| token.constructorArgs   | `[]` (none)                        |
| token.totalSupply       | `1000000000000000000000000000`     |
| contracts               | `[]` (no application contracts)    |

Launch terms, fixed by the launch and the requester and repeated here only for reference:

| Parameter                      | Value                                                               |
| ------------------------------ | ------------------------------------------------------------------- |
| Chain                          | Ethereum, chain id 1                                                |
| pool.pairedCurrency            | IMD, `0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7` (18 decimals)     |
| pool.fee                       | `12500` (1.25%)                                                     |
| pool.tickSpacing               | `60`                                                                |
| pool.initialPrice              | `79228162514264337593543950336` (provenance only; the deployer derives the opening price) |
| economics.poolBps              | `8000` (80% of the supply seeds the pool)                           |
| economics.initialMarketCapWei  | `16395000000000000000000` (16,395 IMD for the whole supply)         |
| economics.remainderTo          | `0x206f5dbf4f135c6183b5a5b99327fa0be34cb4d9` (receives 10%)         |
| Swarm share                    | 10% of the supply, sent by the factory to the launch's MerkleDistributor |

No number in the brief was left open, so the contract has no chosen constants beyond `TOTAL_SUPPLY`.

## After launch

Nothing. The token has no owner and no settings: there is no setter to call, no role to hand over and no
value to configure after deployment.

## Operational responsibilities

- **Launch (IMD):** deploying the token through the factory, funding the distributor, seeding the pool,
  forwarding the remainder, and verifying the source on the block explorer. None of that is done here.
- **Requester:** custody of the 10% sent to `economics.remainderTo`. The token gives that address no
  special power; it is a holder like any other, and losing its key loses those tokens.
- **Holders and integrators:** treat it as a standard 18-decimal ERC-20 that returns `true` on success and
  reverts on failure. Nobody can pause, freeze, reissue or recover tokens.

## Security notes

- Tests passing are not a security audit. The token's logic is OpenZeppelin's audited `ERC20`,
  unmodified; the only code written here is the constructor.
- Checked against the smart-contract security checklist supplied with the task: no external calls
  (reentrancy, unchecked return values and gas forwarding do not apply), no access control to get wrong,
  no oracle, no arithmetic beyond OpenZeppelin's checked balance updates, no `selfdestruct`,
  `delegatecall`, initializer, upgrade path, inline assembly, shift or `abi.encodePacked`.
- Tools run for this delivery: `forge build`, `forge test` (including with the verifier's fuzz seed) and
  `forge fmt --check`. Slither and Mythril were not available and were not run.
- Open items that belong to the launch rather than to this repository: explorer verification of the
  deployed token, and the independent review the launch performs before release.
