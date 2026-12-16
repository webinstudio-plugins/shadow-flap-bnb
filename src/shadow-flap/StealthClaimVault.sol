// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Initializable} from "@openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";
import {Strings} from "@openzeppelin/utils/Strings.sol";
import {DirectLaunchVaultBase} from "src/flap/DirectLaunchVaultBase.sol";
import {VaultUISchema, VaultMethodSchema, FieldDescriptor} from "src/flap/IVaultSchemas.sol";

uint16 constant SHADOW_MIN_CONTRIBUTOR_BPS = 1000;
uint16 constant SHADOW_MAX_CONTRIBUTOR_BPS = 9000;
uint16 constant SHADOW_MAX_RELAYER_FEE_BPS = 500;

interface ISealedCrowdLauncher {
    function creator() external view returns (address);
    function launchedRaise() external view returns (uint256);
    function stealthAllocations(address stealthSigner) external view returns (uint256);
}

/// @title StealthClaimVault
/// @notice Privacy-preserving native BNB tax-revenue vault paired with `SealedCrowdLauncher`.
///         Receives 80% of live Flap V2 pool tax revenue and lets stealth launch participants
///         pull their pro-rata BNB dividends directly to any fresh unlinkable address — even
///         gaslessly via a relayer using front-run-proof EIP-712 signatures.
contract StealthClaimVault is DirectLaunchVaultBase, Initializable {
    using SafeTransferLib for address;
    using Strings for uint256;

    uint16 public constant TOTAL_BPS = 10_000;

    bytes32 private constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant NAME_HASH = keccak256("ShadowFlapVault");
    bytes32 private constant VERSION_HASH = keccak256("1");
    bytes32 public constant STEALTH_REVENUE_CLAIM_TYPEHASH = keccak256(
        "StealthRevenueClaim(address stealthSigner,address recipient,uint16 relayerFeeBps,uint256 nonce,uint256 deadline)"
    );

    address public taxToken;
    address public launcher;
    address public creator;
    uint256 public launchedRaise;
    uint16 public contributorBps;

    uint256 public totalRevenue;
    uint256 public totalPaid;
    uint256 public creatorClaimed;
    mapping(address stealthSigner => uint256 amount) public stealthClaimed;
    mapping(address stealthSigner => uint256 nonce) public claimNonces;

    error ZeroAddress();
    error InvalidContributorBps(uint256 bps);
    error LauncherNotFunded(uint256 launchedRaise_);
    error NothingToClaim();
    error NotCreator();
    error RelayerFeeTooHigh(uint16 bps);
    error SignatureExpired();
    error InvalidSignature();

    event RevenueRecognized(uint256 amount, uint256 totalRevenue);
    event StealthRevenueClaimed(
        address indexed stealthSigner,
        address indexed recipient,
        uint256 netAmount,
        address indexed relayer,
        uint256 relayerFee
    );
    event CreatorRevenueClaimed(address indexed creator, address indexed recipient, uint256 amount);

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(address taxToken_, address launcher_, uint16 contributorBps_) external initializer {
        if (taxToken_ == address(0) || launcher_ == address(0)) revert ZeroAddress();
        if (contributorBps_ < SHADOW_MIN_CONTRIBUTOR_BPS || contributorBps_ > SHADOW_MAX_CONTRIBUTOR_BPS) {
            revert InvalidContributorBps(contributorBps_);
        }
        ISealedCrowdLauncher l = ISealedCrowdLauncher(launcher_);
        uint256 raise_ = l.launchedRaise();
        if (raise_ == 0) revert LauncherNotFunded(raise_);

        taxToken = taxToken_;
        launcher = launcher_;
        creator = l.creator();
        launchedRaise = raise_;
        contributorBps = contributorBps_;
        if (creator == address(0)) revert ZeroAddress();
    }

    receive() external payable {
        _sync();
    }

    function sync() external {
        _sync();
    }

    function version() external pure returns (string memory) {
        return "v1.0.0";
    }

    // ─────────────────────────────────────────────────────────────────────────
    // EIP-712 Stealth Claim Digest
    // ─────────────────────────────────────────────────────────────────────────

    function domainSeparator() public view returns (bytes32) {
        return keccak256(abi.encode(EIP712_DOMAIN_TYPEHASH, NAME_HASH, VERSION_HASH, block.chainid, address(this)));
    }

    function getStealthRevenueDigest(
        address stealthSigner,
        address recipient,
        uint16 relayerFeeBps,
        uint256 nonce,
        uint256 deadline
    ) public view returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(STEALTH_REVENUE_CLAIM_TYPEHASH, stealthSigner, recipient, relayerFeeBps, nonce, deadline)
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(), structHash));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Balance-Delta Accounting
    // ─────────────────────────────────────────────────────────────────────────

    function _sync() internal {
        uint256 seen = address(this).balance + totalPaid;
        if (seen <= totalRevenue) return;
        emit RevenueRecognized(seen - totalRevenue, seen);
        totalRevenue = seen;
    }

    function _revenueNow() internal view returns (uint256 rev) {
        rev = totalRevenue;
        uint256 seen = address(this).balance + totalPaid;
        if (seen > rev) rev = seen;
    }

    function entitledStealth(address stealthSigner) public view returns (uint256) {
        uint256 rev = _revenueNow();
        uint256 pool = (rev * contributorBps) / TOTAL_BPS;
        return (pool * ISealedCrowdLauncher(launcher).stealthAllocations(stealthSigner)) / launchedRaise;
    }

    function claimableStealth(address stealthSigner) public view returns (uint256) {
        uint256 e = entitledStealth(stealthSigner);
        uint256 c = stealthClaimed[stealthSigner];
        return e > c ? e - c : 0;
    }

    function entitledCreator() public view returns (uint256) {
        uint256 rev = _revenueNow();
        uint256 pool = (rev * contributorBps) / TOTAL_BPS;
        return rev - pool;
    }

    function claimableCreator() public view returns (uint256) {
        uint256 e = entitledCreator();
        return e > creatorClaimed ? e - creatorClaimed : 0;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Claims
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Gasless / relayed stealth revenue claim using EIP-712 signature bound to `recipient`.
    function claimToStealth(
        address stealthSigner,
        address recipient,
        uint16 relayerFeeBps,
        uint256 deadline,
        bytes calldata signature
    ) external {
        if (stealthSigner == address(0) || recipient == address(0)) revert ZeroAddress();
        if (relayerFeeBps > SHADOW_MAX_RELAYER_FEE_BPS) revert RelayerFeeTooHigh(relayerFeeBps);
        if (block.timestamp > deadline) revert SignatureExpired();

        uint256 nonce = claimNonces[stealthSigner];
        bytes32 digest = getStealthRevenueDigest(stealthSigner, recipient, relayerFeeBps, nonce, deadline);
        address recovered = ECDSA.tryRecover(digest, signature);
        if (recovered == address(0) || recovered != stealthSigner) revert InvalidSignature();

        claimNonces[stealthSigner] = nonce + 1;
        _sync();
        uint256 gross = claimableStealth(stealthSigner);
        if (gross == 0) revert NothingToClaim();

        uint256 fee = (gross * relayerFeeBps) / TOTAL_BPS;
        uint256 net = gross - fee;

        stealthClaimed[stealthSigner] += gross;
        totalPaid += gross;

        recipient.safeTransferETH(net);
        if (fee > 0) {
            msg.sender.safeTransferETH(fee);
        }
        emit StealthRevenueClaimed(stealthSigner, recipient, net, msg.sender, fee);
    }

    /// @notice Direct stealth claim when `msg.sender == stealthSigner`.
    function claimDirect(address recipient) external {
        if (recipient == address(0)) revert ZeroAddress();
        _sync();
        uint256 amount = claimableStealth(msg.sender);
        if (amount == 0) revert NothingToClaim();

        stealthClaimed[msg.sender] += amount;
        totalPaid += amount;
        recipient.safeTransferETH(amount);
        emit StealthRevenueClaimed(msg.sender, recipient, amount, address(0), 0);
    }

    /// @notice Creator pulls non-contributor share to any recipient address.
    function claimCreator(address recipient) external {
        if (msg.sender != creator) revert NotCreator();
        if (recipient == address(0)) revert ZeroAddress();
        _sync();
        uint256 amount = claimableCreator();
        if (amount == 0) revert NothingToClaim();

        creatorClaimed += amount;
        totalPaid += amount;
        recipient.safeTransferETH(amount);
        emit CreatorRevenueClaimed(creator, recipient, amount);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // IDirectLaunchVault
    // ─────────────────────────────────────────────────────────────────────────

    function description() public view override returns (string memory) {
        return string.concat(
            "StealthClaimVault: native BNB tax revenue is shared ",
            uint256(contributorBps).toString(),
            "/10000 among sealed stealth participants of launcher ",
            Strings.toHexString(launcher),
            " via front-run-proof EIP-712 stealth claims, and the rest goes to creator ",
            Strings.toHexString(creator),
            ". Recognized revenue: ",
            totalRevenue.toString(),
            " wei."
        );
    }

    function vaultUISchema() public pure override returns (VaultUISchema memory schema) {
        schema.vaultType = "StealthClaimVault";
        schema.description =
            "Privacy-preserving revenue share vault: sealed-launch contributors claim BNB tax dividends to fresh stealth addresses via EIP-712 signatures (direct or gasless relayer), while the creator claims the remaining share.";
        schema.methods = new VaultMethodSchema[](4);

        schema.methods[0].name = "claimableStealth";
        schema.methods[0].description = "Claimable BNB for a revealed stealth signer.";
        schema.methods[0].inputs = new FieldDescriptor[](1);
        schema.methods[0].inputs[0] = FieldDescriptor("stealthSigner", "address", "Stealth signer address", 0);
        schema.methods[0].outputs = new FieldDescriptor[](1);
        schema.methods[0].outputs[0] = FieldDescriptor("amount", "uint256", "Claimable BNB", 18);

        schema.methods[1].name = "claimableCreator";
        schema.methods[1].description = "Claimable BNB for the token creator.";
        schema.methods[1].outputs = new FieldDescriptor[](1);
        schema.methods[1].outputs[0] = FieldDescriptor("amount", "uint256", "Claimable BNB", 18);

        schema.methods[2].name = "totalRevenue";
        schema.methods[2].description = "Total BNB tax revenue recognized by the vault.";
        schema.methods[2].outputs = new FieldDescriptor[](1);
        schema.methods[2].outputs[0] = FieldDescriptor("amount", "uint256", "Total BNB received", 18);

        schema.methods[3].name = "claimToStealth";
        schema.methods[3].description = "Claim BNB revenue to a fresh stealth recipient via EIP-712 signature.";
        schema.methods[3].inputs = new FieldDescriptor[](5);
        schema.methods[3].inputs[0] = FieldDescriptor("stealthSigner", "address", "Committed stealth signer", 0);
        schema.methods[3].inputs[1] = FieldDescriptor("recipient", "address", "Fresh stealth destination address", 0);
        schema.methods[3].inputs[2] = FieldDescriptor("relayerFeeBps", "uint16", "Optional relayer tip (0-500 bps)", 0);
        schema.methods[3].inputs[3] = FieldDescriptor("deadline", "uint256", "Signature expiry unix timestamp", 0);
        schema.methods[3].inputs[4] = FieldDescriptor("signature", "bytes", "65-byte EIP-712 signature", 0);
        schema.methods[3].isWriteMethod = true;
    }
}
