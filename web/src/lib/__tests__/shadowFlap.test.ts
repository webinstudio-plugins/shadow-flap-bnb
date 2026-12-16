import { describe, it, expect } from 'vitest';
import {
  createEphemeralStealthKey,
  computeShadowCommitment,
  mineFlapVanitySalt,
  signAndVerifyStealthTokenClaim,
  signAndVerifyStealthRevenueClaim,
} from '../shadowFlapEngine';

describe('ShadowFlap Cryptographic Engine (Exact Solidity Mirror)', () => {
  it('computes deterministic blind commitments hiding stealthSigner and salt', () => {
    const k = createEphemeralStealthKey('Alice');
    const c1 = computeShadowCommitment({
      chainId: 56,
      launcherAddress: '0x2e234DAe75C793f67A35089C9d99245E1C58470b',
      stealthSigner: k.stealthSigner,
      salt: k.salt,
      amountBnb: '3',
    });
    const c2 = computeShadowCommitment({
      chainId: 56,
      launcherAddress: '0x2e234DAe75C793f67A35089C9d99245E1C58470b',
      stealthSigner: k.stealthSigner,
      salt: k.salt,
      amountBnb: '3',
    });
    const cDiffAmt = computeShadowCommitment({
      chainId: 56,
      launcherAddress: '0x2e234DAe75C793f67A35089C9d99245E1C58470b',
      stealthSigner: k.stealthSigner,
      salt: k.salt,
      amountBnb: '3.01',
    });
    expect(c1.commitment).toBe(c2.commitment);
    expect(c1.commitment).not.toBe(cDiffAmt.commitment);
    expect(c1.commitment.startsWith('0x')).toBe(true);
    expect(c1.commitment.length).toBe(66);
  });

  it('mines a genuine CREATE2 vanity salt ending in 0x7777 for Flap Direct Launch Portal', () => {
    const mined = mineFlapVanitySalt('shadowflap-test-seed');
    expect(mined.predictedTokenAddress.toLowerCase().endsWith('7777')).toBe(true);
    expect(mined.attempts).toBeGreaterThan(0);
  });

  it('signs EIP-712 StealthTokenClaim and blocks attacker front-run redirect', async () => {
    const k = createEphemeralStealthKey('Alice');
    const proof = await signAndVerifyStealthTokenClaim({
      privateKey: k.privateKey,
      chainId: 56,
      launcherAddress: '0x2e234DAe75C793f67A35089C9d99245E1C58470b',
      recipient: '0x0000000000000000000000000000000057ea1701',
      nonce: 0n,
      deadline: 1900000000n,
    });
    expect(proof.legitimateValid).toBe(true);
    expect(proof.frontRunBlocked).toBe(true);
  });

  it('signs EIP-712 StealthRevenueClaim with gasless relayer fee and blocks hijack', async () => {
    const k = createEphemeralStealthKey('Bob');
    const proof = await signAndVerifyStealthRevenueClaim({
      privateKey: k.privateKey,
      chainId: 56,
      vaultAddress: '0x5615dEB798BB3E4dFa0139dFa1b3D433Cc23b72f',
      recipient: '0x0000000000000000000000000000000057ea1702',
      relayerFeeBps: 100,
      nonce: 0n,
      deadline: 1900000000n,
    });
    expect(proof.legitimateValid).toBe(true);
    expect(proof.frontRunBlocked).toBe(true);
  });
});
