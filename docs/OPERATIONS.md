# Operations

## Deploy checklist

1. Compile with `./scripts/compile.sh`.
2. Deploy `StalenessPriceOracle(initialSigner, initialWindow)`.
3. Record the deployed address and constructor arguments.
4. Confirm `owner()` and `signer()` on the target chain.
5. Submit one `update` and verify `read()` and `peek()`.

## Storage notes

- `_latest` packs a `uint256` price plus `uint64` timestamp, `uint64` observedAt, and an address.
- `_hasQuote` is a separate boolean slot unless the compiler packs it with adjacent state.
- `_domainChainId` is immutable and costs no storage slot.

## Gas notes

- Direct `update` writes one quote and emits one event.
- `updateSigned` adds one `ecrecover` call.
- `updateBatch` validates all entries before writing; later entries overwrite earlier entries.
- `clearQuote` resets the quote and forces reads to revert until the next update.

## Event surface

- `PriceUpdated` records reporter, price, reporter timestamp, and observed block time.
- `SignerChanged` and `StalenessWindowChanged` track authorized configuration changes.
- `Paused`, `Unpaused`, and `QuoteCleared` are operational audit markers.

## Incident checks

- If `read()` reverts with `StaleQuote`, compare `quoteAge()` with `stalenessWindow()`.
- If `read()` reverts with `NoQuote`, check `clearQuote()` history and the latest `PriceUpdated` event.
- If `updateSigned` fails, confirm the signer address and recompute `digestFor(price, timestamp)`.
