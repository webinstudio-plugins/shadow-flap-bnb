// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPortalTypes, IPortal} from "src/flap/IPortal.sol";
import {Initializable} from "@openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";
import {LauncherBase} from "src/flap/LauncherBase.sol";
import {Distribution, DistributionTarget} from "src/flap/Distribution.sol";
import {IStrategy} from "src/flap/IStrategy.sol";
import {LaunchExtensionHelper} from "src/flap/LaunchExtensionHelper.sol";
import {LauncherDescription} from "src/flap/LauncherHelper.sol";

string constant SHADOW_TITLE_ZH = unicode"盲盒密封公平发射";
string constant SHADOW_TITLE_EN = "Sealed Commit-Reveal Stealth Launch";
string constant SHADOW_SUMMARY_ZH =
    unicode"贡献者在密封阶段仅提交加密承诺，隐藏未来领取地址与仓位关联；揭晓后自动触发 Flap 直连建池，并通过 EIP-712 隐身签名将 50% 预留代币及配套金库交易税收益直接领取至全新隐身地址。";
string constant SHADOW_SUMMARY_EN =
    "Contributors deposit BNB during a blind commit window without exposing their claim identity. After commitments reveal, the launcher seeds a Flap V2 pool directly and lets participants claim both 50% of the token supply and ongoing paired-vault tax revenue to fresh unlinkable stealth addresses via front-run-proof EIP-712 signatures.";

/// @notice Payload for `Portal.newLauncher(factory, abi.encode(ShadowConfig))`.
struct ShadowConfig {
    string name;
    string symbol;
    string meta;
    bytes32 salt;
    uint256 targetRaise;
    uint256 commitDuration;
    uint256 revealDuration;
    address vaultFactory;
    uint16 contributorBps;
}

/// @title SealedCrowdLauncher
/// @notice Privacy-preserving commit-reveal Flap Pool Launch paired with `StealthClaimVault`.
///         Decouples funding wallets from post-launch token and tax-revenue claim wallets
///         using blind commitments + front-run-proof EIP-712 stealth signatures.
contract SealedCrowdLauncher is LauncherBase, Initializable, IStrategy {
    using SafeTransferLib for address;

    struct CommitRecord {
        address funder;
        uint96 amount;
        bytes32 commitment;
        bool revealed;
        bool refunded;
    }

    uint256 public constant TOTAL_SUPPLY = 1_000_000 ether;
    uint256 public constant POOL_TOKEN = TOTAL_SUPPLY / 2;
    uint256 internal constant DISTRIBUTED_TOKEN = TOTAL_SUPPLY - POOL_TOKEN;
    uint256 public constant MIN_FINALIZE_REVEAL = 1 ether;

    bytes32 private constant COMMIT_TAG = keccak256("SHADOWFLAP_COMMIT_V1");
    bytes32 private constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant NAME_HASH = keccak256("ShadowFlapLauncher");
    bytes32 private constant VERSION_HASH = keccak256("1");
    bytes32 public constant STEALTH_TOKEN_CLAIM_TYPEHASH = keccak256(
        "StealthTokenClaim(address stealthSigner,address recipient,uint256 nonce,uint256 deadline)"
    );

    address public hub;
    address public creator;
    bytes32 public launchSalt;
    uint256 public targetRaise;
    uint256 public commitDeadline;
    uint256 public revealDuration;
    uint256 public revealDeadline;
    address public vaultFactory;
    uint16 public contributorBps;

    string public name;
    string public symbol;
    string public meta;

    uint256 public totalCommitted;
    uint256 public totalRevealed;
    uint256 public launchedRaise;
    CommitRecord[] public commits;
    mapping(address stealthSigner => uint256 amount) public stealthAllocations;
    mapping(address stealthSigner => uint256 amount) public claimed;
    mapping(address stealthSigner => uint256 nonce) public claimNonces;

    bool public launched;
    bool public launching;
    bool internal distributionInitialized;

    address public token;
    address public pool;

    event Committed(uint256 indexed commitId, bytes32 indexed commitment, uint256 amount);
    event RevealWindowOpened(uint256 revealDeadline);
    event Revealed(uint256 indexed commitId, address indexed stealthSigner, uint256 amount);
    event Launched(address indexed token, address indexed pool, address indexed vaultFactory, uint256 poolQuote);
    event StealthTokensClaimed(address indexed stealthSigner, address indexed recipient, uint256 amount);
    event Refunded(uint256 indexed commitId, address indexed funder, uint256 amount);

    error InvalidConfig();
    error CommitWindowClosed();
    error ZeroAmount();
    error ZeroCommitment();
    error TargetExceeded();
    error LaunchInProgress();
    error RevealNotOpen();
    error RevealWindowClosed();
    error InvalidCommitId();
    error AlreadyRevealed();
    error AlreadyRefunded();
    error InvalidRevealProof();
    error ZeroAddress();
    error FinalizeUnavailable();
    error UnauthorizedDistribution();
    error NotLaunched();
    error NothingToClaim();
    error SignatureExpired();
    error InvalidSignature();
    error RefundUnavailable();
    error NotFunder();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(address hub_, address creator_, ShadowConfig calldata c) external payable initializer {
        if (hub_ == address(0) || creator_ == address(0) || c.vaultFactory == address(0)) revert InvalidConfig();
        if (c.salt == bytes32(0) || c.targetRaise == 0 || c.commitDuration == 0 || c.revealDuration == 0) {
            revert InvalidConfig();
        }
        if (c.contributorBps == 0) revert InvalidConfig();

        hub = hub_;
        creator = creator_;
        launchSalt = c.salt;
        targetRaise = c.targetRaise;
        commitDeadline = block.timestamp + c.commitDuration;
        revealDuration = c.revealDuration;
        vaultFactory = c.vaultFactory;
        contributorBps = c.contributorBps;
        name = c.name;
        symbol = c.symbol;
        meta = c.meta;

        uint256 fee = IPortal(hub_).SALT_LOCK_FEE();
        if (msg.value != fee) revert InvalidConfig();
        IPortal(hub_).lockSalt{value: fee}(c.salt, uint8(IPortalTypes.LaunchKind.DIRECT_V2_POOL_TAX));
    }

    function _getHub() internal view override returns (address) {
        return hub;
    }

    function _description() internal view override returns (LauncherDescription memory d) {
        d.name = name;
        d.symbol = symbol;
        d.quoteToken = address(0);
        d.targetRaise = targetRaise;
        d.poolTokenRatio = (POOL_TOKEN * 1e18) / TOTAL_SUPPLY;
        d.titleZh = SHADOW_TITLE_ZH;
        d.titleEn = SHADOW_TITLE_EN;
        d.summaryZh = SHADOW_SUMMARY_ZH;
        d.summaryEn = SHADOW_SUMMARY_EN;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Cryptographic Helpers
    // ─────────────────────────────────────────────────────────────────────────

    function computeCommitment(address stealthSigner, bytes32 salt, uint256 amount) public view returns (bytes32) {
        return keccak256(abi.encode(COMMIT_TAG, block.chainid, address(this), stealthSigner, salt, amount));
    }

    function domainSeparator() public view returns (bytes32) {
        return keccak256(abi.encode(EIP712_DOMAIN_TYPEHASH, NAME_HASH, VERSION_HASH, block.chainid, address(this)));
    }

    function getStealthClaimDigest(address stealthSigner, address recipient, uint256 nonce, uint256 deadline)
        public
        view
        returns (bytes32)
    {
        bytes32 structHash = keccak256(
            abi.encode(STEALTH_TOKEN_CLAIM_TYPEHASH, stealthSigner, recipient, nonce, deadline)
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(), structHash));
    }

    function commitCount() external view returns (uint256) {
        return commits.length;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Phase 1: Blind Commit
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Deposit BNB with a blind commitment hiding `stealthSigner` and `salt`.
    function commit(bytes32 commitment) external payable returns (uint256 commitId) {
        if (launching || launched) revert LaunchInProgress();
        if (block.timestamp >= commitDeadline) revert CommitWindowClosed();
        if (msg.value == 0 || msg.value > type(uint96).max) revert ZeroAmount();
        if (commitment == bytes32(0)) revert ZeroCommitment();
        if (totalCommitted + msg.value > targetRaise) revert TargetExceeded();

        commitId = commits.length;
        commits.push(
            CommitRecord({
                funder: msg.sender,
                amount: uint96(msg.value),
                commitment: commitment,
                revealed: false,
                refunded: false
            })
        );
        totalCommitted += msg.value;
        emit Committed(commitId, commitment, msg.value);

        if (totalCommitted == targetRaise) {
            revealDeadline = block.timestamp + revealDuration;
            emit RevealWindowOpened(revealDeadline);
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Phase 2: Permissionless Reveal & Direct Launch
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Reveal a blind commitment (callable by anyone / any relayer to preserve funder unlinkability).
    ///         Once all commitments reveal (`totalRevealed == targetRaise`), launches on Flap immediately.
    function reveal(uint256 commitId, address stealthSigner, bytes32 salt) external {
        if (launching || launched) revert LaunchInProgress();
        if (totalCommitted != targetRaise || revealDeadline == 0) revert RevealNotOpen();
        if (block.timestamp > revealDeadline) revert RevealWindowClosed();
        if (commitId >= commits.length) revert InvalidCommitId();
        if (stealthSigner == address(0)) revert ZeroAddress();

        CommitRecord storage rec = commits[commitId];
        if (rec.revealed) revert AlreadyRevealed();
        if (rec.refunded) revert AlreadyRefunded();

        bytes32 expected = computeCommitment(stealthSigner, salt, uint256(rec.amount));
        if (expected != rec.commitment) revert InvalidRevealProof();

        rec.revealed = true;
        stealthAllocations[stealthSigner] += uint256(rec.amount);
        totalRevealed += uint256(rec.amount);
        emit Revealed(commitId, stealthSigner, uint256(rec.amount));

        if (totalRevealed == targetRaise) {
            _launch(totalRevealed);
        }
    }

    /// @notice Anti-griefing fallback: if `revealDeadline` expires with partial reveals >= MIN_FINALIZE_REVEAL,
    ///         anyone can finalize the Flap launch using `totalRevealed` as `poolQuote`.
    function finalizeLaunchAfterRevealDeadline() external {
        if (launching || launched) revert LaunchInProgress();
        if (totalCommitted != targetRaise || revealDeadline == 0 || block.timestamp <= revealDeadline) {
            revert FinalizeUnavailable();
        }
        if (totalRevealed < MIN_FINALIZE_REVEAL) revert FinalizeUnavailable();
        _launch(totalRevealed);
    }

    /// @notice Refund if target raise was not met by `commitDeadline`, OR refund an unrevealed commitment
    ///         after `revealDeadline` (so non-revealers never lose funds and cannot grief the launch).
    function refund(uint256 commitId) external {
        if (commitId >= commits.length) revert InvalidCommitId();
        CommitRecord storage rec = commits[commitId];
        if (rec.funder != msg.sender) revert NotFunder();
        if (rec.revealed) revert AlreadyRevealed();
        if (rec.refunded) revert AlreadyRefunded();

        bool targetMissed = !launched && totalCommitted < targetRaise && block.timestamp >= commitDeadline;
        bool expiredUnrevealed = totalCommitted == targetRaise && revealDeadline != 0 && block.timestamp > revealDeadline
            && (launched || totalRevealed < MIN_FINALIZE_REVEAL);
        if (!targetMissed && !expiredUnrevealed) revert RefundUnavailable();

        rec.refunded = true;
        uint256 amount = uint256(rec.amount);
        if (targetMissed) {
            totalCommitted -= amount;
        }
        msg.sender.safeTransferETH(amount);
        emit Refunded(commitId, msg.sender, amount);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Launch & Distribution
    // ─────────────────────────────────────────────────────────────────────────

    function _launch(uint256 poolQuote_) private {
        launchedRaise = poolQuote_;
        IPortalTypes.CreateTaxTokenParams memory p = _buildParams(poolQuote_);
        Distribution memory dist = Distribution({
            target: DistributionTarget.EXPLICIT,
            strategy: address(this),
            amount: uint128(DISTRIBUTED_TOKEN),
            configData: ""
        });
        IPortalTypes.CreatorBuyParams memory creatorBuy;

        launching = true;
        (address token_, address pool_) = IPortal(hub).launchTaxTokenV2{value: poolQuote_}(p, dist, creatorBuy);
        launching = false;

        launched = true;
        token = token_;
        pool = pool_;
        emit Launched(token_, pool_, vaultFactory, poolQuote_);
    }

    function initializeDistribution(address token_, uint256 amount, bytes calldata, bytes32) external override onlyHub {
        if (!launching || distributionInitialized) revert UnauthorizedDistribution();
        if (token_ == address(0) || amount != DISTRIBUTED_TOKEN) revert InvalidConfig();
        distributionInitialized = true;
        token = token_;
        token_.safeTransferFrom(msg.sender, address(this), amount);
        emit FlapDistributionInitialized(token_, amount);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Phase 3: Front-Run-Proof Stealth Token Claims
    // ─────────────────────────────────────────────────────────────────────────

    function claimableTokens(address stealthSigner) public view returns (uint256) {
        if (!launched || launchedRaise == 0) return 0;
        uint256 entitled = (stealthAllocations[stealthSigner] * DISTRIBUTED_TOKEN) / launchedRaise;
        uint256 c = claimed[stealthSigner];
        return entitled > c ? entitled - c : 0;
    }

    /// @notice Direct claim by `stealthSigner` to any chosen `recipient`.
    function claimDirect(address recipient) external {
        if (recipient == address(0)) revert ZeroAddress();
        _executeTokenClaim(msg.sender, recipient);
    }

    /// @notice Gasless / relayed stealth claim: any relayer or fresh 0-history wallet can submit
    ///         `stealthSigner`'s EIP-712 signature bound to `recipient`, `nonce`, and `deadline`.
    function claimToStealth(address stealthSigner, address recipient, uint256 deadline, bytes calldata signature)
        external
    {
        if (stealthSigner == address(0) || recipient == address(0)) revert ZeroAddress();
        if (block.timestamp > deadline) revert SignatureExpired();

        uint256 nonce = claimNonces[stealthSigner];
        bytes32 digest = getStealthClaimDigest(stealthSigner, recipient, nonce, deadline);
        address recovered = ECDSA.tryRecover(digest, signature);
        if (recovered == address(0) || recovered != stealthSigner) revert InvalidSignature();

        claimNonces[stealthSigner] = nonce + 1;
        _executeTokenClaim(stealthSigner, recipient);
    }

    function _executeTokenClaim(address stealthSigner, address recipient) private {
        if (!launched) revert NotLaunched();
        uint256 amount = claimableTokens(stealthSigner);
        if (amount == 0) revert NothingToClaim();

        claimed[stealthSigner] += amount;
        token.safeTransfer(recipient, amount);
        emit StealthTokensClaimed(stealthSigner, recipient, amount);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Flap Direct Launch Params
    // ─────────────────────────────────────────────────────────────────────────

    function _buildParams(uint256 poolQuote_) private view returns (IPortalTypes.CreateTaxTokenParams memory p) {
        p.name = name;
        p.symbol = symbol;
        p.meta = meta;
        p.totalSupply = TOTAL_SUPPLY;
        p.salt = launchSalt;
        p.quoteToken = address(0);
        p.dexId = 0;
        p.poolQuote = poolQuote_;
        p.poolToken = POOL_TOKEN;
        p.buyTaxRate = 300;
        p.sellTaxRate = 500;
        p.taxDuration = 30 days;
        p.antiFarmerDuration = 1 days;
        p.feeConfigs = _feeConfigs();
        p.exemptAddrs = new address[](0);
        (p.extensionID, p.extensionData) = LaunchExtensionHelper.encodeCreator(creator);
    }

    function _feeConfigs() private view returns (IPortalTypes.FeeConfig[] memory fees) {
        fees = new IPortalTypes.FeeConfig[](2);
        fees[0] = IPortalTypes.FeeConfig({
            feeType: IPortalTypes.FeeSlotType.VAULT,
            bps: 8000,
            configData: abi.encode(
                IPortalTypes.FeeConfigVault({
                    vaultFactory: vaultFactory,
                    vaultData: abi.encode(address(this), contributorBps)
                })
            )
        });
        fees[1] = IPortalTypes.FeeConfig({feeType: IPortalTypes.FeeSlotType.DEFLATION, bps: 2000, configData: ""});
    }
}
