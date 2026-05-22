// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title StalenessPriceOracle
/// @notice Stores one signed price quote and rejects reads after a configurable freshness window.
/// @dev Self-contained: no imports, libraries, or external calls beyond ecrecover.
contract StalenessPriceOracle {
    struct Quote {
        uint256 price;
        uint64 timestamp;
        uint64 observedAt;
        address reporter;
    }

    uint64 public constant MAX_FUTURE_SKEW = 5 minutes;
    uint64 public constant MAX_STALENESS_WINDOW = 7 days;
    uint256 public constant MIN_PRICE = 1;
    uint256 public constant MAX_PRICE = 1e30;
    uint256 private constant SECP256K1N_HALF = 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

    address public owner;
    address public signer;
    uint64 public stalenessWindow;
    bool public paused;

    Quote private _latest;
    bool private _hasQuote;
    uint256 private immutable _domainChainId;

    event PriceUpdated(address indexed reporter, uint256 price, uint64 timestamp, uint64 observedAt);
    event SignerChanged(address indexed previousSigner, address indexed newSigner);
    event StalenessWindowChanged(uint64 previousWindow, uint64 newWindow);
    event OwnerChanged(address indexed previousOwner, address indexed newOwner);
    event Paused(address indexed account);
    event Unpaused(address indexed account);
    event QuoteCleared(address indexed account);

    error NotOwner();
    error NotSigner();
    error ZeroAddress();
    error InvalidPrice();
    error InvalidTimestamp();
    error TimestampInFuture();
    error TimestampTooOld();
    error StaleQuote();
    error NoQuote();
    error ContractPaused();
    error ContractNotPaused();
    error InvalidSignature();
    error InvalidStalenessWindow();
    error BatchLengthMismatch();
    error EmptyBatch();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier onlySigner() {
        if (msg.sender != signer) revert NotSigner();
        _;
    }

    modifier whenNotPaused() {
        if (paused) revert ContractPaused();
        _;
    }

    modifier whenPaused() {
        if (!paused) revert ContractNotPaused();
        _;
    }

    /// @param initialSigner Address allowed to submit direct updates.
    /// @param initialStalenessWindow Seconds after quote timestamp before reads revert.
    constructor(address initialSigner, uint64 initialStalenessWindow) {
        if (initialSigner == address(0)) revert ZeroAddress();
        if (initialStalenessWindow == 0 || initialStalenessWindow > MAX_STALENESS_WINDOW) {
            revert InvalidStalenessWindow();
        }

        owner = msg.sender;
        signer = initialSigner;
        stalenessWindow = initialStalenessWindow;
        _domainChainId = block.chainid;

        emit OwnerChanged(address(0), msg.sender);
        emit SignerChanged(address(0), initialSigner);
        emit StalenessWindowChanged(0, initialStalenessWindow);
    }

    /// @notice Submit a price quote from the configured signer.
    /// @param price Quote value, bounded by MIN_PRICE and MAX_PRICE.
    /// @param timestamp Quote timestamp supplied by the reporter.
    function update(uint256 price, uint64 timestamp) external onlySigner whenNotPaused {
        _validate(price, timestamp);
        _store(price, timestamp, msg.sender);
    }

    /// @notice Submit a price quote with an EIP-191 signature from the configured signer.
    /// @dev The signer address is recovered locally; msg.sender may be any relayer.
    function updateSigned(uint256 price, uint64 timestamp, bytes calldata signature) external whenNotPaused {
        _validate(price, timestamp);
        bytes32 digest = _digest(price, timestamp);
        if (_recover(digest, signature) != signer) revert InvalidSignature();
        _store(price, timestamp, msg.sender);
    }

    /// @notice Submit several direct quotes in one transaction.
    /// @dev Each entry is validated before any entry is stored.
    function updateBatch(uint256[] calldata prices, uint64[] calldata timestamps) external onlySigner whenNotPaused {
        uint256 length = prices.length;
        if (length != timestamps.length) revert BatchLengthMismatch();
        if (length == 0) revert EmptyBatch();

        for (uint256 i = 0; i < length; i++) {
            _validate(prices[i], timestamps[i]);
        }
        for (uint256 i = 0; i < length; i++) {
            _store(prices[i], timestamps[i], msg.sender);
        }
    }

    /// @notice Read the current quote and revert if it is missing or stale.
    /// @return price Latest price.
    /// @return timestamp Latest quote timestamp.
    /// @return observedAt Block timestamp when the quote was stored.
    /// @return reporter Address that submitted the transaction.
    function read() external view returns (uint256 price, uint64 timestamp, uint64 observedAt, address reporter) {
        if (!_hasQuote) revert NoQuote();
        Quote memory quote = _latest;
        if (quote.timestamp + stalenessWindow < block.timestamp) revert StaleQuote();
        return (quote.price, quote.timestamp, quote.observedAt, quote.reporter);
    }

    /// @notice Inspect the latest quote without reverting on staleness.
    function peek()
        external
        view
        returns (bool valid, uint256 price, uint64 timestamp, uint64 observedAt, address reporter)
    {
        if (!_hasQuote) {
            return (false, 0, 0, 0, address(0));
        }
        Quote memory quote = _latest;
        valid = quote.timestamp + stalenessWindow >= block.timestamp;
        return (valid, quote.price, quote.timestamp, quote.observedAt, quote.reporter);
    }

    /// @notice Return whether a stored quote exists and is inside the freshness window.
    function isFresh() external view returns (bool) {
        if (!_hasQuote) return false;
        return _latest.timestamp + stalenessWindow >= block.timestamp;
    }

    /// @notice Return the age of the latest quote in seconds.
    function quoteAge() external view returns (uint256) {
        if (!_hasQuote) revert NoQuote();
        if (block.timestamp <= _latest.timestamp) return 0;
        return block.timestamp - _latest.timestamp;
    }

    /// @notice Return the digest the signer must sign for updateSigned.
    function digestFor(uint256 price, uint64 timestamp) external view returns (bytes32) {
        return _digest(price, timestamp);
    }

    /// @notice Replace the signer allowed to submit updates.
    function setSigner(address newSigner) external onlyOwner {
        if (newSigner == address(0)) revert ZeroAddress();
        address previous = signer;
        signer = newSigner;
        emit SignerChanged(previous, newSigner);
    }

    /// @notice Change the freshness window used by read, peek, and isFresh.
    function setStalenessWindow(uint64 newWindow) external onlyOwner {
        if (newWindow == 0 || newWindow > MAX_STALENESS_WINDOW) revert InvalidStalenessWindow();
        uint64 previous = stalenessWindow;
        stalenessWindow = newWindow;
        emit StalenessWindowChanged(previous, newWindow);
    }

    /// @notice Pause new quote submissions. Reads remain available.
    function pause() external onlyOwner whenNotPaused {
        paused = true;
        emit Paused(msg.sender);
    }

    /// @notice Resume quote submissions.
    function unpause() external onlyOwner whenPaused {
        paused = false;
        emit Unpaused(msg.sender);
    }

    /// @notice Remove the stored quote. Reads revert with NoQuote until the next update.
    function clearQuote() external onlyOwner {
        delete _latest;
        _hasQuote = false;
        emit QuoteCleared(msg.sender);
    }

    /// @notice Transfer contract ownership.
    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        address previous = owner;
        owner = newOwner;
        emit OwnerChanged(previous, newOwner);
    }

    function _validate(uint256 price, uint64 timestamp) private view {
        if (price < MIN_PRICE || price > MAX_PRICE) revert InvalidPrice();
        if (timestamp == 0) revert InvalidTimestamp();
        if (timestamp > block.timestamp + MAX_FUTURE_SKEW) revert TimestampInFuture();
        if (timestamp + stalenessWindow < block.timestamp) revert TimestampTooOld();
    }

    function _store(uint256 price, uint64 timestamp, address reporter) private {
        _latest = Quote({price: price, timestamp: timestamp, observedAt: uint64(block.timestamp), reporter: reporter});
        _hasQuote = true;
        emit PriceUpdated(reporter, price, timestamp, uint64(block.timestamp));
    }

    function _digest(uint256 price, uint64 timestamp) private view returns (bytes32) {
        bytes32 inner = keccak256(abi.encodePacked(_domainChainId, address(this), price, timestamp));
        return keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", inner));
    }

    function _recover(bytes32 digest, bytes calldata signature) private pure returns (address) {
        if (signature.length != 65) revert InvalidSignature();

        bytes32 r;
        bytes32 s;
        uint8 v;
        assembly {
            r := calldataload(signature.offset)
            s := calldataload(add(signature.offset, 32))
            v := byte(0, calldataload(add(signature.offset, 64)))
        }

        if (v < 27) v += 27;
        if (v != 27 && v != 28) revert InvalidSignature();
        if (uint256(s) > SECP256K1N_HALF) revert InvalidSignature();

        address recovered = ecrecover(digest, v, r, s);
        if (recovered == address(0)) revert InvalidSignature();
        return recovered;
    }
}
