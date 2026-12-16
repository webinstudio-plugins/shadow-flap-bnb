// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPortal, IPortalTypes} from "src/flap/IPortal.sol";
import {LibClone} from "solady/utils/LibClone.sol";
import {UpgradeableBeacon} from "solady/utils/UpgradeableBeacon.sol";
import {DirectLaunchVaultFactoryBase} from "src/flap/DirectLaunchVaultFactoryBase.sol";
import {Distribution} from "src/flap/Distribution.sol";
import {VaultDataSchema, FieldDescriptor, FactoryPolicy} from "src/flap/IVaultSchemas.sol";
import {
    StealthClaimVault,
    ISealedCrowdLauncher,
    SHADOW_MIN_CONTRIBUTOR_BPS,
    SHADOW_MAX_CONTRIBUTOR_BPS
} from "./StealthClaimVault.sol";

interface ISealedCrowdLauncherCheck is ISealedCrowdLauncher {
    function launching() external view returns (bool);
}

/// @title StealthClaimVaultFactory
/// @notice Vault factory paired with `SealedCrowdLauncherFactory` (`pl-v1` Direct Launch spec).
contract StealthClaimVaultFactory is DirectLaunchVaultFactoryBase {
    address public immutable beacon;
    address public immutable launcherFactory;

    uint16 public constant VAULT_SLOT_BPS = 8000;

    error NotFromLauncherFactory(address launcher);
    error VaultDataLauncherMismatch(address expected, address got);
    error VaultSlotBpsMismatch(uint16 got, uint16 expected);
    error NativeQuoteOnly(address quoteToken);
    error LauncherNotLaunching(address launcher);
    error LauncherNotFunded(uint256 launchedRaise_);
    error InvalidContributorBps(uint256 bps);

    event FlapVaultImplementationUpgraded(address implementation);
    event StealthVaultCreated(address indexed vault, address indexed token, address indexed launcher);

    constructor(address launcherFactory_) {
        if (launcherFactory_ == address(0)) revert ZeroAddress();
        launcherFactory = launcherFactory_;
        beacon = address(new UpgradeableBeacon(address(this), address(new StealthClaimVault())));
    }

    function newVault(address token, address creator, uint8 launchKind, bytes calldata launchParams)
        external
        override
        onlyHub
        returns (address vault)
    {
        (IPortalTypes.CreateTaxTokenParams memory p, Distribution memory d, bytes memory vaultData) =
            _validateLaunch(token, creator, launchKind, launchParams);
        _requireNoReserveDistribution(d);

        if (IPortal(_getHub()).getLauncher(creator).launcherFactory != launcherFactory) {
            revert NotFromLauncherFactory(creator);
        }

        if (vaultData.length != 64) revert InvalidVaultData();
        (address named, uint256 bps) = abi.decode(vaultData, (address, uint256));
        if (named != creator) revert VaultDataLauncherMismatch(creator, named);
        if (bps < SHADOW_MIN_CONTRIBUTOR_BPS || bps > SHADOW_MAX_CONTRIBUTOR_BPS) {
            revert InvalidContributorBps(bps);
        }

        if (p.quoteToken != address(0)) revert NativeQuoteOnly(p.quoteToken);
        uint16 slotBps = _vaultSlotBps(p.feeConfigs);
        if (slotBps != VAULT_SLOT_BPS) revert VaultSlotBpsMismatch(slotBps, VAULT_SLOT_BPS);

        ISealedCrowdLauncherCheck l = ISealedCrowdLauncherCheck(creator);
        if (!l.launching()) revert LauncherNotLaunching(creator);
        if (l.launchedRaise() == 0) revert LauncherNotFunded(l.launchedRaise());

        vault = LibClone.deployDeterministicERC1967BeaconProxy(beacon, bytes32(uint256(uint160(token))));
        StealthClaimVault(payable(vault)).initialize(token, creator, uint16(bps));
        emit StealthVaultCreated(vault, token, creator);
    }

    function _vaultSlotBps(IPortalTypes.FeeConfig[] memory fees) internal view returns (uint16) {
        for (uint256 i; i < fees.length; ++i) {
            if (fees[i].feeType != IPortalTypes.FeeSlotType.VAULT) continue;
            IPortalTypes.FeeConfigVault memory v = abi.decode(fees[i].configData, (IPortalTypes.FeeConfigVault));
            if (v.vaultFactory == address(this)) return fees[i].bps;
        }
        return 0;
    }

    function vaultDataSchema() public pure override returns (VaultDataSchema memory schema) {
        schema.description =
            "StealthClaimVault: shares native BNB tax revenue between revealed stealth signers of SealedCrowdLauncher (pro rata, EIP-712 claimable to fresh stealth addresses) and the token creator.";
        schema.fields = new FieldDescriptor[](2);
        schema.fields[0] = FieldDescriptor("launcher", "address", "The SealedCrowdLauncher that is launching", 0);
        schema.fields[1] = FieldDescriptor("contributorBps", "uint16", "Contributors' share in bps (1000-9000)", 0);
    }

    function isQuoteTokenSupported(address quoteToken) public pure override returns (bool) {
        return quoteToken == address(0);
    }

    function factorySpecVersion() public pure override returns (string memory) {
        return "pl-v1";
    }

    function tokenCreationPolicies() public pure override returns (FactoryPolicy[] memory policies) {
        policies = new FactoryPolicy[](2);
        policies[0] = FactoryPolicy({
            target: "quoteToken",
            operator: "eq",
            value: abi.encode(address(0)),
            description: "Native BNB quote only."
        });
        policies[1] = FactoryPolicy({
            target: "vaultSlotBps",
            operator: "eq",
            value: abi.encode(uint256(VAULT_SLOT_BPS)),
            description: "The VAULT slot must take exactly 80% of the tax."
        });
    }

    function upgradeVaultImplementation(address newImplementation) external override onlyGuardian {
        UpgradeableBeacon(beacon).upgradeTo(newImplementation);
        emit FlapVaultImplementationUpgraded(newImplementation);
    }

    function beaconImplementation() external view returns (address) {
        return UpgradeableBeacon(beacon).implementation();
    }
}
