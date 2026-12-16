import { useState } from 'react'
import { formatEther, isAddress, parseEther, zeroAddress } from 'viem'
import { Dices, FileSignature, ShieldAlert, ShieldCheck } from 'lucide-react'
import { createEphemeralStealthKey, signAndVerifyStealthRevenueClaim, signAndVerifyStealthTokenClaim, type EphemeralStealthKey, type SignedStealthClaimProof } from './lib/shadowFlapEngine'
import { CopyValue, launcherAddress, PanelHead, vaultAddress, type Chain } from './ui'
import type { Entry } from './CommitStudio'

const fresh = () => createEphemeralStealthKey('Recipient').stealthSigner
function payout(wei: bigint) {
  const [whole, fraction] = formatEther(wei).split('.')
  return BigInt(whole).toLocaleString('en-US') + (fraction ? '.' + fraction : '')
}
const validAddress = (value: string) => isAddress(value) && value !== zeroAddress

export function ClaimLab({chain, signer, entries}: {chain: Chain, signer: EphemeralStealthKey, entries: Entry[]}) {
  const [index, setIndex] = useState(0)
  const [recipient, setRecipient] = useState<string>(fresh)
  const [attacker, setAttacker] = useState('0x00000000000000000000000000000000bad00001')
  const [revenue, setRevenue] = useState(false)
  const [bps, setBps] = useState(100)
  const [busy, setBusy] = useState(false)
  const [proof, setProof] = useState<SignedStealthClaimProof>()
  const [error, setError] = useState('')
  const key = entries[index]?.signer ?? signer
  const amount = entries[index]?.amountWei ?? parseEther('3')
  // Fork configuration assumes full reveal. Tax example uses 1 BNB of DEX tax.
  const gross = (revenue ? parseEther('0.56') : parseEther('500000')) * amount / parseEther('10')
  const tip = gross * BigInt(revenue ? bps : 0) / 10000n
  const domain = revenue ? 'ShadowFlapVault' : 'ShadowFlapLauncher'
  const contract = revenue ? vaultAddress : launcherAddress
  const validation = !validAddress(recipient) ? 'Enter a valid, nonzero recipient address.' :
    !validAddress(attacker) ? 'Enter a valid, nonzero attacker address.' :
    recipient.toLowerCase() === attacker.toLowerCase() ? 'Use a different address for the attacker.' : ''

  function clear() { setProof(undefined); setError('') }
  async function sign() {
    if (validation || !isAddress(recipient) || !isAddress(attacker)) return
    clear()
    setBusy(true)
    const parameters = {
      privateKey: key.privateKey,
      chainId: chain,
      recipient,
      attackerAddress: attacker,
      nonce: 0n,
      deadline: BigInt(Math.floor(Date.now() / 1000) + 3600)
    }
    try {
      setProof(revenue
        ? await signAndVerifyStealthRevenueClaim({...parameters, vaultAddress, relayerFeeBps: bps})
        : await signAndVerifyStealthTokenClaim({...parameters, launcherAddress}))
    } catch {
      setError('Could not sign and recover this claim. Check both addresses and try again.')
    } finally {
      setBusy(false)
    }
  }
  return <div className="stack">
    <section className="plate">
      <PanelHead icon={FileSignature} title="Stealth Claim & MEV Front-Run Lab"><span className="tag pulse">EIP-712</span></PanelHead>
      <fieldset className="pad stack" disabled={busy} onChange={clear}>
        <div className="split">
          <div className="stack">
            <div className="toggle">
              {[false, true].map(value => <button key={String(value)} aria-pressed={revenue === value} onClick={() => {setRevenue(value); clear()}}>
                {value ? '80% DEX Tax Revenue Vault' : '50% Reserved Token Supply'}
              </button>)}
            </div>
            <label htmlFor="recipient">Fresh recipient address</label>
            <div className="control">
              <textarea id="recipient" rows={1} value={recipient} spellCheck={false} onChange={e => setRecipient(e.target.value.trim())}/>
              <button className="bare" title="Generate fresh recipient" aria-label="Generate fresh recipient" onClick={() => {clear(); setRecipient(fresh())}}><Dices size={18}/></button>
            </div>
            <label htmlFor="attacker">Attacker address</label>
            <div className="control"><textarea id="attacker" rows={1} spellCheck={false} value={attacker} onChange={e => setAttacker(e.target.value.trim())}/></div>
            <div className="row"><label htmlFor="fee">Gasless relayer tip</label><em>{revenue ? bps + ' bps' : '0 bps · Vault only'}</em></div>
            <input id="fee" type="range" min="0" max="500" value={revenue ? bps : 0} disabled={!revenue} onChange={e => setBps(+e.target.value)}/>
          </div>
          <div className="bay stack domain">
            <h3>{domain} v1 · Chain {chain}</h3>
            <span>Verifying contract · test fixture</span><CopyValue label="verifying contract" value={contract}/>
            <div className="row"><span>Stealth signer</span>
              {entries.length > 0 && <select aria-label="Local commitment" value={index} onChange={e => setIndex(+e.target.value)}>
                {entries.map((entry, i) => <option key={entry.commitment} value={i}>Commit #{i} · {formatEther(entry.amountWei)} BNB</option>)}
              </select>}
            </div>
            <CopyValue label="expected signer" value={key.stealthSigner}/>
            <p>Example payout for {formatEther(amount)} of 10 BNB revealed. {revenue ? 'Of 1 BNB in tax, 80% goes to the vault and 70% of that goes to contributors.' : 'Contributors split the 500,000 reserved tokens.'}</p>
            <p>Generated recipients are disposable. Address history is unchecked. No transfer occurs.</p>
          </div>
        </div>
        {(validation || error) && <div className="error" role="alert">{validation || error}</div>}
        <button className="primary" onClick={sign} disabled={!!validation}><ShieldCheck size={18}/>{busy ? 'Recovering signers…' : 'Sign & Stress-Test EIP-712 Stealth Claim'}</button>
      </fieldset>
    </section>
    <div className="split proofs" aria-live="polite">
      <section className="plate legitimate">
        <PanelHead icon={ShieldCheck} title="Legitimate Relayed Claim"><b className="pulse">{proof && (proof.legitimateValid ? 'PASS' : 'FAILED')}</b></PanelHead>
        <div className="pad stack">
          {!proof ? <p>Sign to recover the signer and calculate the net payout.</p> : <>
            <code>ECDSA.tryRecover {proof.legitimateValid ? '==' : '!='} stealthSigner</code>
            <span>Recovered signer</span><CopyValue value={proof.recoveredLegitimate} label="recovered signer"/>
            <span>65-byte signature</span><CopyValue label="signature" value={proof.signature}/>
            <span>Recipient</span><CopyValue label="recipient" value={proof.recipient}/>
            <div className="row"><strong>Net payout</strong><strong>{payout(gross-tip)} {revenue ? 'BNB' : 'tokens'}</strong></div>
            <div className="row">Relayer tip<span>{formatEther(tip)} BNB · {proof.relayerFeeBps} bps</span></div>
          </>}
        </div>
      </section>
      <section className="plate hijack">
        <PanelHead icon={ShieldAlert} title="Mempool Front-Run Hijack">{proof && <b>{proof.frontRunBlocked ? 'BLOCKED' : 'UNBLOCKED'}</b>}</PanelHead>
        <div className="pad stack">
          {!proof ? <p>The lab tests the same signature with the attacker as recipient.</p> : <>
            <code>{proof.frontRunBlocked ? 'Reverts InvalidSignature()' : 'Unexpected matching signer'}</code>
            <span>Recovered after substitution</span><CopyValue label="mismatched signer" value={proof.recoveredIfHijacked}/>
            <span>Substituted recipient</span><CopyValue label="attacker" value={proof.attackerAddress}/>
            <p>The attacker copied the signature and changed only the recipient. {proof.frontRunBlocked && 'That changes the signed digest. The recovered address no longer matches the stealth signer, so the contract rejects the claim.'}</p>
            <p>Nonce {proof.nonce.toString()} · Deadline {new Date(Number(proof.deadline)*1000).toUTCString()}</p>
          </>}
        </div>
      </section>
    </div>
  </div>
}
