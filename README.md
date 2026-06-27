# stale-price-oracle

Staleness-aware price oracle for one signed quote. Store a price, reject stale reads, keep the surface small.

## Quick start

Clone and compile with a stock solc:

```sh
git clone https://github.com/hakursandeep53885/stale-price-oracle.git
cd stale-price-oracle
./scripts/compile.sh
```

Expected shape:

```text
$ ./scripts/compile.sh
solc, the solidity compiler commandline interface
Version: 0.8.24+commit.e11b9ed9.Linux.g++
wrote /work/stale-price-oracle/build
```

## How it works

`PriceOracle.sol` keeps one `Quote` in storage: price, reporter timestamp, observed block time, and reporter address.

- `update(price, ts)` is restricted to the configured signer.
- `updateSigned(price, ts, sig)` accepts an EIP-191 signature from the signer and lets any relayer submit it.
- `read()` reverts with `NoQuote` or `StaleQuote`; `peek()` returns a validity flag instead.
- `setStalenessWindow` is owner-only and capped at seven days.

## API

```solidity
function update(uint256 price, uint64 timestamp) external;
function updateSigned(uint256 price, uint64 timestamp, bytes calldata signature) external;
function updateBatch(uint256[] calldata prices, uint64[] calldata timestamps) external;
function read() external view returns (uint256, uint64, uint64, address);
function peek() external view returns (bool, uint256, uint64, uint64, address);
function isFresh() external view returns (bool);
function quoteAge() external view returns (uint256);
function digestFor(uint256 price, uint64 timestamp) external view returns (bytes32);
```

Admin calls:

```solidity
function setSigner(address newSigner) external;
function setStalenessWindow(uint64 newWindow) external;
function pause() external;
function unpause() external;
function clearQuote() external;
function transferOwnership(address newOwner) external;
```

## Events and limits

Every write emits `PriceUpdated`. Admin changes emit `SignerChanged`, `StalenessWindowChanged`, `OwnerChanged`, `Paused`, `Unpaused`, or `QuoteCleared`.

Prices must be between `1` and `1e30`. Future timestamps may be at most five minutes ahead. A quote older than the current staleness window cannot be stored and cannot be read.

## Development

The compile script is the only build step:

```sh
./scripts/compile.sh
```

It writes `PriceOracle.bin` and `PriceOracle.abi` under `build/`. Review `docs/OPERATIONS.md` before deploying.

## License

MIT. See `LICENSE`.
