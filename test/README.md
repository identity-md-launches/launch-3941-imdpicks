The IMDPicks tests check the existing token: name `IMDPicks`, symbol `IMDPICKS`, 18 decimals,
and exactly `1_000_000_000 * 10**18` units minted once to the constructor's caller.
Only files under `test/` were changed. No implementation, configuration or dependency changes
are needed; the existing vendored forge-std and OpenZeppelin sources are sufficient offline.

| File | Coverage |
| --- | --- |
| [IMDPicks.t.sol](IMDPicks.t.sol) | Existing metadata, constructor event, contract-deployer, transfer, launch-flow and failure tests. Admin probes now encode valid arguments for every signature, including both boolean values, so malformed ABI data cannot conceal an implemented privileged function. |
| [IMDPicks.edge.t.sol](IMDPicks.edge.t.sol) | 28 additional unit/fuzz tests for boundary amounts, address aliasing, approval isolation and revocation, complete rollback after failure, event/return behavior, malformed calldata, contract recipients and nonpayable calls. |
| [IMDPicks.invariant.t.sol](IMDPicks.invariant.t.sol) | Four global properties after randomized calls, a final whole-balance transfer check, and a deterministic test of the handler's accounting and rejection paths. |

The five invariant-discovery passes from the supplied Pashov fizz reference were applied locally;
no subagents or external services were used. The supplied Trail of Bits reference informed input
bounds, explicit edge examples and the review for vacuous properties. The test implementations
are original, using the project's existing Foundry conventions.

| Discovery pass | Property and evidence | Executable checks |
| --- | --- | --- |
| Conservation | Fixed supply and complete balance accounting; `src/IMDPicks.sol:15` and `:18`, and the inherited ERC20 balance ledger. | `invariant_totalSupplyIsFixed`, `invariant_holdersAccountForTheWholeSupply`, `invariant_eachBalanceMatchesAuthorizedTransfers`. |
| State transitions | Only an approval changes its owner–spender pair; finite delegated spends consume exactly the amount, infinite approvals persist, and failed operations roll back. See vendored `ERC20.sol:120`, `:142`, `:273`, `:294`. | Allowance invariant, successful and rejecting handler actions, `_reject` accounting snapshots, revocation/replay/isolation unit tests. |
| Round trips | Exact integer-unit transfers preserve holdings over A → B → A, and split delegated payments have the same accounting as one payment. See `ERC20.sol:176`. | `roundTrip` handler and repeated-round-trip/split-spend fuzz tests, plus a one-wei example. There are no share conversions or rounding routines. |
| Unauthorized movement and liveness | Neither deployer nor spender can move someone else's balance without enough allowance; valid holders retain the ability to transfer their complete balance. See `ERC20.sol:159`, `:176`, `:294`. | Failure tests, correctly encoded admin probes, `rejectOverAllowance`, `rejectDelegatedOverBalance`, `transferFullBalance`, and `afterInvariant`. |
| ERC-20 behavior | Zero and self-transfers, Transfer/Approval events, distinct/aliased participants, zero-address rejection, and finite versus maximum allowances. See `ERC20.sol:99`, `:120`, `:142`, `:203`, `:282`. | Explicit edge tests and handler assertions on returns/events. |

These are specification/accounting properties for this plain ERC-20. The maximum allowance
sentinel and exact custom errors are also explicit compatibility checks against its vendored
OpenZeppelin implementation. Synthetic zero-caller tests exercise defensive guards only;
they do not imply that a real wallet can originate a transaction from the zero address.

The invariant handler uses five active holders and a passive recipient at the token's own address.
All holders are funded through real transfers in setup. Initial issuance comes from the requested
supply; subsequent gross credits/debits and allowance expectations come from successful operations.
The model never copies `balanceOf` or `allowance` into its expected state. Every holder's balance and
every active owner–spender pair is compared with that independent history, so a transfer to the wrong
holder cannot pass just because aggregate supply is conserved.

Thirteen explicitly selected handler actions cover transfer, approval, delegated transfer, revocation,
approve-and-spend, full-balance transfer, self-transfer, round trip, and five rejection paths. Expected
reverts are checked with their exact errors; unexpected reverts fail under the existing configuration.
The token sink participates in conservation, but is never impersonated to send or approve. Assertions
that the token can never hold tokens or native ETH are deliberately not global properties: tokens can
be transferred to it and ETH can be forced into an account.

The deterministic handler test reaches nonzero direct/delegated transfers, finite and infinite approvals,
every rejection action, and a funded sink. The randomized run uses 256 sequences of depth 64, configured
inline in the test file. `afterInvariant` checks that calls beyond setup occurred, then moves each
holder's full remaining balance and rechecks all four properties. Each of the five new stateless fuzz
properties uses 1,000 runs; inputs use `bound` without discarded assumptions.

The wallet-gas requirement is not applicable to the current token. The production paths in
`src/IMDPicks.sol`, inherited `ERC20.sol`, and `Context.sol` contain no `gasleft()` decisions, fixed-gas
forwarding, external calls or failed-call catches. The supplied WalletGas helper was reviewed but is
not needed for those paths. Low-level calls in the tests are rejection probes, not token entry points.

Reproduce the build and suite from the repository root, keeping generated files in disposable scratch:

```sh
forge build --offline --out test/scratch/out --cache-path test/scratch/cache
FOUNDRY_FUZZ_SEED=0xea0b5709b9763a266e542de371cee09fab57528cf6cff570435ccb10bb8bfed5 \
  forge test --offline --out test/scratch/out --cache-path test/scratch/cache
```

Validation: the offline build succeeded. The seeded suite passed 64 tests with zero failures and zero
skips, including 16,384 randomized handler calls across all 13 actions and all four invariant checks.
Foundry groups the four invariant functions into one reported invariant test. Expected token reverts
were handled by their explicit assertions; there were no unexpected handler reverts or discards.

No implementation defect was found, and no failing behavior was asserted to be correct. There are no
missing inputs for the local token suite and no fabricated results. The supplied protected checks were
reviewed as launch requirements; their full factory/Uniswap/ownership harness was not executed here.
Those checks depend on launch framework contracts and attested deployment inputs outside this token
project. The existing launch-flow test verifies exact token transfers using local actors, not a real
Uniswap pool. No fork, deployment, RPC, credential, broadcast, or environment-reading test is included.
