// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {LibClone} from "solady/utils/LibClone.sol";
import {UpgradeableBeacon} from "solady/utils/UpgradeableBeacon.sol";
import {LauncherFactoryBase} from "src/flap/LauncherFactoryBase.sol";
import {LauncherDataSchema, FieldDescriptor} from "src/flap/IVaultSchemas.sol";
import {SealedCrowdLauncher, ShadowConfig} from "./SealedCrowdLauncher.sol";
import {SHADOW_MIN_CONTRIBUTOR_BPS, SHADOW_MAX_CONTRIBUTOR_BPS} from "./StealthClaimVault.sol";

/// @title SealedCrowdLauncherFactory
/// @notice Beacon-upgradeable Flap Launcher factory for `SealedCrowdLauncher` paired with `StealthClaimVaultFactory`.
contract SealedCrowdLauncherFactory is LauncherFactoryBase {
    address public immutable hub;
    address public immutable guardian;
    address public immutable beacon;
    address public immutable pairedVaultFactory;

    uint256 public constant MIN_TARGET = 1 ether;
    uint256 public constant MAX_TARGET = 10_000 ether;
    uint256 public constant MAX_COMMIT_DURATION = 14 days;
    uint256 public constant MIN_REVEAL_DURATION = 10 minutes;
    uint256 public constant MAX_REVEAL_DURATION = 7 days;

    error ZeroAddress();
    error WrongVaultFactory(address got, address expected);
    error InvalidContributorBps(uint256 bps);
    error TargetOutOfRange(uint256 got);
    error CommitDurationOutOfRange(uint256 got);
    error RevealDurationOutOfRange(uint256 got);
    error EmptyField();
    error InvalidData();

    event SealedLauncherCreated(address indexed launcher, address indexed creator, bytes32 launchSalt);
    event FlapLauncherImplementationUpgraded(address implementation);

    constructor(address hub_, address guardian_, address pairedVaultFactory_) {
        if (hub_ == address(0) || guardian_ == address(0) || pairedVaultFactory_ == address(0)) revert ZeroAddress();
        hub = hub_;
        guardian = guardian_;
        pairedVaultFactory = pairedVaultFactory_;
        beacon = address(new UpgradeableBeacon(address(this), address(new SealedCrowdLauncher())));
    }

    function _getHub() internal view override returns (address) {
        return hub;
    }

    function _getGuardian() internal view override returns (address) {
        return guardian;
    }

    function _newLauncher(address creator, bytes calldata data) internal override returns (address launcher) {
        ShadowConfig memory c = abi.decode(data, (ShadowConfig));
        if (keccak256(abi.encode(c)) != keccak256(data)) revert InvalidData();

        if (c.vaultFactory != pairedVaultFactory) revert WrongVaultFactory(c.vaultFactory, pairedVaultFactory);
        if (c.contributorBps < SHADOW_MIN_CONTRIBUTOR_BPS || c.contributorBps > SHADOW_MAX_CONTRIBUTOR_BPS) {
            revert InvalidContributorBps(c.contributorBps);
        }
        if (c.targetRaise < MIN_TARGET || c.targetRaise > MAX_TARGET) revert TargetOutOfRange(c.targetRaise);
        if (c.commitDuration == 0 || c.commitDuration > MAX_COMMIT_DURATION) {
            revert CommitDurationOutOfRange(c.commitDuration);
        }
        if (c.revealDuration < MIN_REVEAL_DURATION || c.revealDuration > MAX_REVEAL_DURATION) {
            revert RevealDurationOutOfRange(c.revealDuration);
        }
        if (bytes(c.name).length == 0 || bytes(c.symbol).length == 0 || c.salt == bytes32(0)) revert EmptyField();

        launcher = LibClone.deployDeterministicERC1967BeaconProxy(beacon, c.salt);
        SealedCrowdLauncher(launcher).initialize{value: msg.value}(hub, creator, c);
        emit SealedLauncherCreated(launcher, creator, c.salt);
    }

    function upgradeVaultImplementation(address newImplementation) external override onlyGuardian {
        UpgradeableBeacon(beacon).upgradeTo(newImplementation);
        emit FlapLauncherImplementationUpgraded(newImplementation);
    }

    function beaconImplementation() external view returns (address) {
        return UpgradeableBeacon(beacon).implementation();
    }

    function launcherDataSchema() external pure override returns (LauncherDataSchema memory schema) {
        schema.description =
            "Sealed commit-reveal fair launch: contributors deposit BNB behind blind commitments, reveal stealth signers after the cap fills, seed a Flap V2 pool directly, and claim both tokens and tax revenue to fresh stealth addresses via EIP-712 signatures.";
        FieldDescriptor[] memory f = new FieldDescriptor[](9);
        f[0] = FieldDescriptor("name", "string", "Token name", 0);
        f[1] = FieldDescriptor("symbol", "string", "Token symbol", 0);
        f[2] = FieldDescriptor("meta", "string", "Metadata URI", 0);
        f[3] = FieldDescriptor("salt", "bytes32", "Vanity-mined launch salt (ends in 0x7777)", 0);
        f[4] = FieldDescriptor("targetRaise", "uint256", "BNB target (1 to 10000)", 18);
        f[5] = FieldDescriptor("commitDuration", "uint256", "Blind commit window in seconds (max 14 days)", 0);
        f[6] = FieldDescriptor("revealDuration", "uint256", "Reveal window in seconds (10 min to 7 days)", 0);
        f[7] = FieldDescriptor("vaultFactory", "address", "Paired StealthClaimVaultFactory", 0);
        f[8] = FieldDescriptor("contributorBps", "uint16", "Contributors' revenue share in bps (1000-9000)", 0);
        schema.fields = f;
    }
}
