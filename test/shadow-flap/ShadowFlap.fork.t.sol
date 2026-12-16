// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/token/ERC20/IERC20.sol";

import {IPortalTypes} from "src/flap/IPortal.sol";
import {Distribution} from "src/flap/Distribution.sol";
import {SealedCrowdLauncher, ShadowConfig} from "src/shadow-flap/SealedCrowdLauncher.sol";
import {SealedCrowdLauncherFactory} from "src/shadow-flap/SealedCrowdLauncherFactory.sol";
import {StealthClaimVault} from "src/shadow-flap/StealthClaimVault.sol";
import {StealthClaimVaultFactory} from "src/shadow-flap/StealthClaimVaultFactory.sol";
import {ForkBase} from "test/ForkBase.sol";

abstract contract ShadowFlapFork is ForkBase {
    bytes4 private constant CREATION_PAUSED = bytes4(keccak256("CreationPaused()"));

    StealthClaimVaultFactory internal stealthVaultFactory;
    SealedCrowdLauncherFactory internal sealedLauncherFactory;

    // Ephemeral stealth signers (never receive funding txs on-chain!)
    uint256 internal constant ALICE_STEALTH_PK = 0xA11CE57EA17B0001;
    uint256 internal constant BOB_STEALTH_PK = 0xB0B57EA17B0002;
    address internal aliceStealthSigner;
    address internal bobStealthSigner;

    // Fresh 0-history stealth claim destination addresses (zero on-chain link to alice/bob!)
    address internal aliceFreshRecipient = address(uint160(0x57EA1701));
    address internal bobFreshRecipient = address(uint160(0x57EA1702));
    address internal relayer = address(uint160(0x57EA1799));
    address internal attacker = address(uint160(0xBAD00001));

    function _deployShadowPair() internal {
        aliceStealthSigner = vm.addr(ALICE_STEALTH_PK);
        bobStealthSigner = vm.addr(BOB_STEALTH_PK);
        vm.deal(relayer, 1 ether);
        vm.deal(attacker, 1 ether);

        uint256 nonce = vm.getNonce(address(this));
        address predictedLauncherFactory = vm.computeCreateAddress(address(this), nonce + 1);
        stealthVaultFactory = new StealthClaimVaultFactory(predictedLauncherFactory);
        sealedLauncherFactory = new SealedCrowdLauncherFactory(portalAddr, guardian, address(stealthVaultFactory));
        assertEq(address(sealedLauncherFactory), predictedLauncherFactory, "CREATE prediction matched");
    }

    function _shadowConfig(bytes32 seed) internal returns (ShadowConfig memory c) {
        c.name = "ShadowFlap Shielded";
        c.symbol = "SHDW";
        c.meta = "bafkreig4y5nwb4izyilbbmiydumvkld446d4k7j4ohg3x3q2lfel3fo4yq";
        c.salt = _mineSalt(seed);
        c.targetRaise = 10 ether;
        c.commitDuration = 1 days;
        c.revealDuration = 6 hours;
        c.vaultFactory = address(stealthVaultFactory);
        c.contributorBps = 7000; // 70% to stealth contributors, 30% to creator
    }

    function _signDigest(uint256 pk, bytes32 digest) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }

    /// @notice Full end-to-end privacy journey on live Flap Portal:
    ///         Blind Commit -> Relayed Reveal -> Live Flap Direct Launch -> Real DEX Swap Tax
    ///         -> Front-Run-Proof EIP-712 Stealth Token Claim + Gasless Relayed Stealth Tax Claim!
    function test_01_shadowFlap_fullStealthLaunchTradingAndGaslessClaims() public {
        _deployShadowPair();
        _openLauncherFactory(address(sealedLauncherFactory));
        _openVaultFactory(address(stealthVaultFactory));

        ShadowConfig memory c = _shadowConfig("shadow-full-journey");
        vm.recordLogs();
        SealedCrowdLauncher launcher = SealedCrowdLauncher(
            payable(_newLauncher(address(sealedLauncherFactory), abi.encode(c)))
        );
        Vm.Log[] memory creation = vm.getRecordedLogs();
        assertEq(
            portal.getLauncher(address(launcher)).launcherFactory,
            address(sealedLauncherFactory),
            "Portal recorded SealedCrowdLauncher"
        );
        _assertLauncherDescription(address(launcher), c.name, c.symbol, c.targetRaise, creation);

        // Phase 1 & 2: Blind Commit -> Relayed Reveal -> Auto Flap Direct Launch
        {
            bytes32 aliceSalt = keccak256("alice-secret-salt-v1");
            bytes32 bobSalt = keccak256("bob-secret-salt-v1");
            bytes32 aliceCommit = launcher.computeCommitment(aliceStealthSigner, aliceSalt, 3 ether);
            bytes32 bobCommit = launcher.computeCommitment(bobStealthSigner, bobSalt, 7 ether);

            vm.prank(alice);
            uint256 id0 = launcher.commit{value: 3 ether}(aliceCommit);
            assertEq(id0, 0);
            assertEq(launcher.revealDeadline(), 0, "reveal stays closed until target met");

            vm.prank(bob);
            uint256 id1 = launcher.commit{value: 7 ether}(bobCommit);
            assertEq(id1, 1);
            assertGt(launcher.revealDeadline(), block.timestamp, "reveal opened once target met");
            assertFalse(launcher.launched(), "not launched until commitments revealed");

            // Wrong salt/signer reveal reverts
            vm.prank(relayer);
            vm.expectRevert(SealedCrowdLauncher.InvalidRevealProof.selector);
            launcher.reveal(0, bobStealthSigner, aliceSalt);

            // Relayed Reveal (neither alice nor bob touches chain; relayer submits reveals!)
            vm.prank(relayer);
            launcher.reveal(0, aliceStealthSigner, aliceSalt);
            assertFalse(launcher.launched(), "waits for remaining commit");

            vm.recordLogs();
            vm.prank(relayer);
            launcher.reveal(1, bobStealthSigner, bobSalt);
            Vm.Log[] memory logs = vm.getRecordedLogs();
            assertEq(_launchedCreator(logs, launcher.token()), creator, "FlapDirectLaunched reports human creator");
        }

        assertTrue(launcher.launched(), "launched automatically when 100% revealed");
        address token = launcher.token();
        assertTrue(token != address(0), "live tax token deployed");

        (address vaultAddr, address vaultFactoryAddr) = portal.getLaunchVault(token);
        assertEq(vaultFactoryAddr, address(stealthVaultFactory), "paired StealthClaimVault deployed");
        StealthClaimVault vault = StealthClaimVault(payable(vaultAddr));
        assertEq(vault.launcher(), address(launcher));
        assertEq(vault.creator(), creator);

        // Phase 3A: Front-run attack check + relayed stealth token claims
        _assertStealthTokenClaims(launcher, token);

        // Phase 3B: Live DEX trading generates real tax -> 80% flows into StealthClaimVault!
        uint256 vaultBefore = vaultAddr.balance;
        _generateTaxAndDispatch(token);
        uint256 revenue = vaultAddr.balance - vaultBefore;
        assertGt(revenue, 0, "live DEX swaps paid native BNB tax to StealthClaimVault");

        // Phase 3C: Gasless stealth tax revenue claims via relayer + creator claim
        _assertStealthRevenueClaims(vault, revenue);
    }

    function _assertStealthTokenClaims(SealedCrowdLauncher launcher, address token) internal {
        uint256 deadline = block.timestamp + 1 hours;
        bytes memory aliceTokSig = _signDigest(
            ALICE_STEALTH_PK, launcher.getStealthClaimDigest(aliceStealthSigner, aliceFreshRecipient, 0, deadline)
        );

        // Attacker tries to redirect Alice's signature to attacker's own address -> REVERTS!
        vm.prank(attacker);
        vm.expectRevert(SealedCrowdLauncher.InvalidSignature.selector);
        launcher.claimToStealth(aliceStealthSigner, attacker, deadline, aliceTokSig);

        // Relayer legitimately executes Alice stealth token claim to brand-new fresh address!
        vm.prank(relayer);
        launcher.claimToStealth(aliceStealthSigner, aliceFreshRecipient, deadline, aliceTokSig);

        // Replay attack check -> REVERTS!
        vm.prank(attacker);
        vm.expectRevert(SealedCrowdLauncher.InvalidSignature.selector);
        launcher.claimToStealth(aliceStealthSigner, aliceFreshRecipient, deadline, aliceTokSig);

        bytes memory bobTokSig = _signDigest(
            BOB_STEALTH_PK, launcher.getStealthClaimDigest(bobStealthSigner, bobFreshRecipient, 0, deadline)
        );
        vm.prank(relayer);
        launcher.claimToStealth(bobStealthSigner, bobFreshRecipient, deadline, bobTokSig);

        uint256 reserved = launcher.TOTAL_SUPPLY() - launcher.POOL_TOKEN();
        assertEq(IERC20(token).balanceOf(aliceFreshRecipient), reserved * 3 / 10, "alice stealth 30%");
        assertEq(IERC20(token).balanceOf(bobFreshRecipient), reserved * 7 / 10, "bob stealth 70%");
        assertEq(IERC20(token).balanceOf(alice), 0, "funding wallet alice receives 0 tokens");
        assertEq(IERC20(token).balanceOf(bob), 0, "funding wallet bob receives 0 tokens");
    }

    function _assertStealthRevenueClaims(StealthClaimVault vault, uint256 revenue) internal {
        uint256 revDeadline = block.timestamp + 1 hours;
        uint256 poolShare = (revenue * 7000) / 10_000;
        _assertAliceStealthRevenue(vault, poolShare, revDeadline);
        _assertBobAndCreatorRevenue(vault, revenue, poolShare, revDeadline);
    }

    function _assertAliceStealthRevenue(StealthClaimVault vault, uint256 poolShare, uint256 revDeadline) internal {
        uint16 relayerFeeBps = 100; // 1%
        bytes memory sig = _signDigest(
            ALICE_STEALTH_PK,
            vault.getStealthRevenueDigest(aliceStealthSigner, aliceFreshRecipient, relayerFeeBps, 0, revDeadline)
        );
        vm.prank(attacker);
        vm.expectRevert(StealthClaimVault.InvalidSignature.selector);
        vault.claimToStealth(aliceStealthSigner, attacker, relayerFeeBps, revDeadline, sig);

        uint256 relayerBefore = relayer.balance;
        uint256 aliceFreshBefore = aliceFreshRecipient.balance;
        vm.prank(relayer);
        vault.claimToStealth(aliceStealthSigner, aliceFreshRecipient, relayerFeeBps, revDeadline, sig);

        uint256 aliceGross = (poolShare * 3) / 10;
        uint256 tip = (aliceGross * relayerFeeBps) / 10_000;
        assertEq(aliceFreshRecipient.balance - aliceFreshBefore, aliceGross - tip, "alice stealth BNB net");
        assertEq(relayer.balance - relayerBefore, tip, "relayer gasless tip paid");
    }

    function _assertBobAndCreatorRevenue(
        StealthClaimVault vault,
        uint256 revenue,
        uint256 poolShare,
        uint256 revDeadline
    ) internal {
        bytes memory bobSig = _signDigest(
            BOB_STEALTH_PK, vault.getStealthRevenueDigest(bobStealthSigner, bobFreshRecipient, 0, 0, revDeadline)
        );
        uint256 bobFreshBefore = bobFreshRecipient.balance;
        vm.prank(relayer);
        vault.claimToStealth(bobStealthSigner, bobFreshRecipient, 0, revDeadline, bobSig);
        assertEq(bobFreshRecipient.balance - bobFreshBefore, (poolShare * 7) / 10, "bob stealth BNB 0-fee");

        address creatorTreasury = address(uint160(0x57EA17C0));
        vm.prank(creator);
        vault.claimCreator(creatorTreasury);
        assertEq(creatorTreasury.balance, revenue - poolShare, "creator 30% BNB share");
        assertApproxEqAbs(address(vault).balance, 0, 3, "vault fully accounted & paid out");
    }

    /// @notice Anti-griefing test: Bob refuses to reveal -> after revealDeadline, Alice's reveal still launches
    ///         cleanly via `finalizeLaunchAfterRevealDeadline()`, AND Bob can safely refund his unrevealed BNB!
    function test_02_shadowFlap_antiGriefingPartialRevealAndUnrevealedRefund() public {
        _deployShadowPair();
        _openLauncherFactory(address(sealedLauncherFactory));
        _openVaultFactory(address(stealthVaultFactory));

        ShadowConfig memory c = _shadowConfig("shadow-anti-grief");
        SealedCrowdLauncher launcher = SealedCrowdLauncher(
            payable(_newLauncher(address(sealedLauncherFactory), abi.encode(c)))
        );

        bytes32 aliceSalt = keccak256("alice-antigrief");
        bytes32 bobSalt = keccak256("bob-griefer-never-reveals");
        bytes32 aliceC = launcher.computeCommitment(aliceStealthSigner, aliceSalt, 6 ether);
        bytes32 bobC = launcher.computeCommitment(bobStealthSigner, bobSalt, 4 ether);
        vm.prank(alice);
        launcher.commit{value: 6 ether}(aliceC);
        vm.prank(bob);
        launcher.commit{value: 4 ether}(bobC);

        // Only Alice reveals
        vm.prank(relayer);
        launcher.reveal(0, aliceStealthSigner, aliceSalt);

        // Before revealDeadline, finalize reverts
        vm.expectRevert(SealedCrowdLauncher.FinalizeUnavailable.selector);
        launcher.finalizeLaunchAfterRevealDeadline();

        // Warp past revealDeadline -> anyone can finalize launch with 6 BNB poolQuote!
        vm.warp(launcher.revealDeadline() + 1);
        launcher.finalizeLaunchAfterRevealDeadline();
        assertTrue(launcher.launched(), "anti-griefing launch succeeded with revealed liquidity");
        assertEq(launcher.launchedRaise(), 6 ether);

        // Alice stealth recipient gets 100% of the 50% reserved supply
        uint256 dl = block.timestamp + 1 hours;
        bytes memory sig = _signDigest(
            ALICE_STEALTH_PK, launcher.getStealthClaimDigest(aliceStealthSigner, aliceFreshRecipient, 0, dl)
        );
        launcher.claimToStealth(aliceStealthSigner, aliceFreshRecipient, dl, sig);
        assertEq(IERC20(launcher.token()).balanceOf(aliceFreshRecipient), launcher.TOTAL_SUPPLY() / 2);

        // Bob's unrevealed 4 BNB is NEVER stuck -> Bob safely pulls refund!
        uint256 bobBefore = bob.balance;
        vm.prank(bob);
        launcher.refund(1);
        assertEq(bob.balance - bobBefore, 4 ether, "unrevealed commitment safely refunded");
    }

    /// @notice Security & Audit checklist: Stranger launcher rejected + Guardian-only Beacon upgrades!
    function test_03_shadowFlap_securityGatesAndGuardianBeaconUpgrades() public {
        _deployShadowPair();
        _unpause();
        _openVaultFactory(address(stealthVaultFactory));

        // 1. Non-recorded stranger cannot invoke StealthClaimVaultFactory
        IPortalTypes.FeeConfig[] memory fees = new IPortalTypes.FeeConfig[](2);
        fees[0] = IPortalTypes.FeeConfig({
            feeType: IPortalTypes.FeeSlotType.VAULT,
            bps: 8000,
            configData: abi.encode(
                IPortalTypes.FeeConfigVault({
                    vaultFactory: address(stealthVaultFactory),
                    vaultData: abi.encode(creator, uint16(7000))
                })
            )
        });
        fees[1] = IPortalTypes.FeeConfig({feeType: IPortalTypes.FeeSlotType.DEFLATION, bps: 2000, configData: ""});

        IPortalTypes.CreateTaxTokenParams memory p;
        p.name = "Stranger";
        p.symbol = "STR";
        p.meta = "bafkreig4y5nwb4izyilbbmiydumvkld446d4k7j4ohg3x3q2lfel3fo4yq";
        p.totalSupply = 1_000_000 ether;
        p.salt = _mineSalt("shadow-stranger");
        p.poolQuote = 10 ether;
        p.poolToken = 1_000_000 ether;
        p.buyTaxRate = 300;
        p.sellTaxRate = 500;
        p.taxDuration = 30 days;
        p.antiFarmerDuration = 1 days;
        p.feeConfigs = fees;
        Distribution memory d;
        IPortalTypes.CreatorBuyParams memory noBuy;

        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(StealthClaimVaultFactory.NotFromLauncherFactory.selector, creator));
        portal.launchTaxTokenV2{value: 10 ether}(p, d, noBuy);

        // 2. Non-guardian cannot upgrade beacons; Guardian succeeds!
        address newLauncherImpl = address(new SealedCrowdLauncher());
        address newVaultImpl = address(new StealthClaimVault());

        vm.prank(attacker);
        vm.expectRevert();
        sealedLauncherFactory.upgradeVaultImplementation(newLauncherImpl);

        vm.prank(attacker);
        vm.expectRevert();
        stealthVaultFactory.upgradeVaultImplementation(newVaultImpl);

        vm.prank(guardian);
        sealedLauncherFactory.upgradeVaultImplementation(newLauncherImpl);
        assertEq(sealedLauncherFactory.beaconImplementation(), newLauncherImpl);

        vm.prank(guardian);
        stealthVaultFactory.upgradeVaultImplementation(newVaultImpl);
        assertEq(stealthVaultFactory.beaconImplementation(), newVaultImpl);
    }

    /// @notice Target missed refund flow: commitDeadline passes under target -> contributors pull 100% refund.
    function test_04_shadowFlap_missedTargetFullRefund() public {
        _deployShadowPair();
        _openLauncherFactory(address(sealedLauncherFactory));
        _openVaultFactory(address(stealthVaultFactory));

        ShadowConfig memory c = _shadowConfig("shadow-refund");
        SealedCrowdLauncher launcher = SealedCrowdLauncher(
            payable(_newLauncher(address(sealedLauncherFactory), abi.encode(c)))
        );

        bytes32 aliceSalt = keccak256("alice-refund-salt");
        bytes32 aliceC = launcher.computeCommitment(aliceStealthSigner, aliceSalt, 2 ether);
        vm.prank(alice);
        launcher.commit{value: 2 ether}(aliceC);

        // Cannot refund before commitDeadline
        vm.prank(alice);
        vm.expectRevert(SealedCrowdLauncher.RefundUnavailable.selector);
        launcher.refund(0);

        // Warp past commitDeadline -> Alice reclaims full 2 BNB
        vm.warp(launcher.commitDeadline() + 1);
        uint256 beforeBal = alice.balance;
        vm.prank(alice);
        launcher.refund(0);
        assertEq(alice.balance - beforeBal, 2 ether, "full refund after missed target");
        assertEq(launcher.totalCommitted(), 0);
    }

    /// @notice Direct audit-checklist coverage: non-Hub `newVault()` revert, invalid config revert before deploy,
    ///         direct `initializeDistribution` non-Hub revert, spurious `sync()` idempotency, AND full state
    ///         survival across Guardian Beacon upgrades on live deployed proxies.
    function test_05_shadowFlap_directNonHubInvalidDataAndUpgradeStateRetention() public {
        _deployShadowPair();
        _openLauncherFactory(address(sealedLauncherFactory));
        _openVaultFactory(address(stealthVaultFactory));

        // 1. Direct non-Hub call to StealthClaimVaultFactory.newVault reverts
        vm.prank(attacker);
        vm.expectRevert();
        stealthVaultFactory.newVault(address(0x1234), creator, 1, "");

        // 2. Quote policy check & spec version check
        assertTrue(stealthVaultFactory.isQuoteTokenSupported(address(0)), "native BNB supported");
        assertFalse(stealthVaultFactory.isQuoteTokenSupported(wbnb), "non-native quote rejected");
        assertEq(stealthVaultFactory.factorySpecVersion(), "pl-v1", "pl-v1 spec");

        // 3. Invalid contributorBps rejected before deploying launcher proxy
        ShadowConfig memory badCfg = _shadowConfig("shadow-bad-bps");
        badCfg.contributorBps = 9500; // > 9000 max
        uint256 lockFee = portal.SALT_LOCK_FEE();
        vm.prank(creator);
        vm.expectRevert();
        portal.newLauncher{value: lockFee}(address(sealedLauncherFactory), abi.encode(badCfg));

        // 4. Launch a real pair, verify non-Hub initializeDistribution reverts, then upgrade BOTH Beacons and verify state survives!
        ShadowConfig memory c = _shadowConfig("shadow-upgrade-state");
        SealedCrowdLauncher launcher = SealedCrowdLauncher(
            payable(_newLauncher(address(sealedLauncherFactory), abi.encode(c)))
        );

        vm.prank(attacker);
        vm.expectRevert();
        launcher.initializeDistribution(address(0x1234), 500_000 ether, "", bytes32(0));

        bytes32 salt = keccak256("alice-upgrade-salt");
        bytes32 commitHash = launcher.computeCommitment(aliceStealthSigner, salt, 10 ether);
        vm.prank(alice);
        launcher.commit{value: 10 ether}(commitHash);
        vm.prank(relayer);
        launcher.reveal(0, aliceStealthSigner, salt);
        assertTrue(launcher.launched());

        (address vaultAddr,) = portal.getLaunchVault(launcher.token());
        StealthClaimVault vault = StealthClaimVault(payable(vaultAddr));

        // Direct native revenue + spurious second sync() must be idempotent (credited once!)
        vm.deal(trader, 5 ether);
        vm.prank(trader);
        (bool ok,) = vaultAddr.call{value: 2 ether}("");
        assertTrue(ok);
        uint256 revBefore = vault.totalRevenue();
        assertEq(revBefore, 2 ether, "receive credited 2 BNB");
        vault.sync();
        assertEq(vault.totalRevenue(), revBefore, "spurious sync is idempotent");

        // Guardian upgrades BOTH launcher and vault beacons live while funds & allocations exist
        address newLauncherImpl = address(new SealedCrowdLauncher());
        address newVaultImpl = address(new StealthClaimVault());
        vm.startPrank(guardian);
        sealedLauncherFactory.upgradeVaultImplementation(newLauncherImpl);
        stealthVaultFactory.upgradeVaultImplementation(newVaultImpl);
        vm.stopPrank();

        // State survives intact AND post-upgrade stealth claim pays out cleanly!
        assertEq(vault.totalRevenue(), 2 ether, "vault totalRevenue survived upgrade");
        assertEq(vault.creator(), creator, "vault creator survived upgrade");
        assertEq(launcher.stealthAllocations(aliceStealthSigner), 10 ether, "launcher allocation survived upgrade");

        uint256 dl = block.timestamp + 1 hours;
        bytes memory sig = _signDigest(
            ALICE_STEALTH_PK, vault.getStealthRevenueDigest(aliceStealthSigner, aliceFreshRecipient, 0, 0, dl)
        );
        uint256 balBefore = aliceFreshRecipient.balance;
        vm.prank(relayer);
        vault.claimToStealth(aliceStealthSigner, aliceFreshRecipient, 0, dl, sig);
        assertEq(aliceFreshRecipient.balance - balBefore, 1.4 ether, "post-upgrade 70% stealth claim succeeded");
    }
}
