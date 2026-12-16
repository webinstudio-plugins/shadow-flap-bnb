import { useEffect, useState } from 'react'
import { formatEther, parseEther, type Hex } from 'viem'
import { ArrowRight, Check, CircleCheck, Clock3, Cpu, Dices, Eye, Fingerprint, KeyRound, Layers, LoaderCircle, LockKeyhole, Pickaxe, RefreshCw, RotateCcw, ShieldCheck } from 'lucide-react'
import { computeShadowCommitment, FLAP_TOKEN_IMPL_ADDRESS, type EphemeralStealthKey, type MinedVanitySaltResult } from './lib/shadowFlapEngine'
import { ChainIcon, CopyValue, launcherAddress, Network, number, PanelHead, type NetworkProps } from './ui'

const defaultSeed = 'shadowflap-launch-01'
const target = parseEther('10')
export type Entry = {commitment: Hex, amountWei: bigint, signer: EphemeralStealthKey, revealed: boolean}

function Miner() {
  const [seed, setSeed] = useState(defaultSeed)
  const [job, setJob] = useState<{seed: string} | null>({seed: defaultSeed})
  const [result, setResult] = useState<MinedVanitySaltResult>()
  const [error, setError] = useState('')
  useEffect(() => {
    if (!job) return
    const worker = new Worker(new URL('./miner.worker.ts', import.meta.url), {type: 'module'})
    worker.onmessage = ({data}) => {
      setResult(data.result)
      setError(data.error || '')
      setJob(null)
    }
    worker.onerror = () => { setError('Worker unavailable. Reload to retry.'); setJob(null) }
    worker.postMessage(job.seed)
    return () => worker.terminate()
  }, [job])

  function changeSeed(text: string) {
    setSeed(text)
    setResult(undefined)
    setJob(null)
    setError('')
  }
  return <section className="plate miner">
    <PanelHead icon={Pickaxe} title={<><em className="pulse">0x7777</em> Vanity Salt Miner</>}>
      <span className="tag">CREATE2</span>
    </PanelHead>
    <form className="pad stack" onSubmit={e => {
      e.preventDefault()
      setResult(undefined)
      setError('')
      setJob({seed})
    }}>
      <label htmlFor="seed">Seed phrase</label>
      <div className="control">
        <input id="seed" spellCheck={false} autoComplete="off" value={seed} placeholder={defaultSeed} onChange={e => changeSeed(e.target.value)}/>
        <button type="button" className="bare" title="Randomize seed" aria-label="Randomize seed" onClick={() => changeSeed('shadowflap-' + crypto.randomUUID().slice(0,8))}><Dices size={18}/></button>
      </div>
      <button className="primary" disabled={!seed.trim() || !!job}>{job ? <><LoaderCircle className="spin" size={18}/>Mining 0x7777…</> : <><Pickaxe size={17}/>Mine 0x7777 Vanity Salt</>}</button>
      <div className="result bay" aria-live="polite">
        <div className="row"><h3>Predicted token address</h3>
          {result && <span className="verified"><CircleCheck size={14}/> Match</span>}
        </div>
        {result ? <CopyValue label="predicted token address" value={result.predictedTokenAddress}>{result.predictedTokenAddress.slice(0, 26)}<wbr/>{result.predictedTokenAddress.slice(26, -4)}<mark>7777</mark></CopyValue> :
          <p>{job ? 'Searching EIP-1167 clone addresses…' : error || 'Mine a salt to predict the Flap token address.'}</p>}
        <h3>Mined salt <span>bytes32</span></h3>
        {result ? <CopyValue label="mined salt" value={result.salt}/> : <code>—</code>}
        <div className="stats">
          <span><Cpu size={16}/><strong>{result ? number(result.attempts) : '—'}</strong> iterations</span>
          <span><Clock3 size={16}/><strong>{result ? number(result.elapsedMs) : '—'}</strong> ms</span>
        </div>
      </div>
      <p className="note"><ShieldCheck size={16}/>Mined locally using Flap’s EIP-1167 clone bytecode.</p>
      <details><summary>Flap token implementation</summary>
        <div className="bay"><CopyValue label="token implementation" value={FLAP_TOKEN_IMPL_ADDRESS}/>Mining predicts the token address. It does not reserve the salt on-chain.</div>
      </details>
    </form>
  </section>
}

type Props = NetworkProps & {
  signer: EphemeralStealthKey
  entries: Entry[]
  setEntries: (entries: Entry[]) => void
  generate: () => void
}

function Builder({chain, onChain, signer, entries, setEntries, generate}: Props) {
  const [amount, setAmount] = useState('3.0')
  const total = entries.reduce((sum, entry) => sum + entry.amountWei, 0n)
  const left = target - total
  const valid = /^(?:[0-9]+(?:\.[0-9]{0,18})?|\.[0-9]{1,18})$/.test(amount)
  const wei = valid ? parseEther(amount) : 0n
  const error = !valid || !wei ? 'Enter a positive amount with up to 18 decimals.' :
    wei > left ? 'Only ' + formatEther(left) + ' BNB remains in this pool.' : ''
  const draft = error ? null : computeShadowCommitment({chainId: chain, launcherAddress, ...signer, amountBnb: amount})
  const progress = Number(total * 10000n / target) / 100

  function commit() {
    if (!draft) return
    setEntries([...entries, {...draft, signer, revealed: false}])
    generate()
    if (wei < left && wei * 2n > left) setAmount(formatEther(left - wei))
  }
  function reveal(index: number) {
    const entry = entries[index]
    const {commitment} = computeShadowCommitment({chainId: chain, launcherAddress, ...entry.signer, amountBnb: formatEther(entry.amountWei)})
    if (commitment === entry.commitment) setEntries(entries.map((e, i) => i === index ? {...e, revealed: true} : e))
  }
  const revealed = entries.every(entry => entry.revealed)
  return <section className="plate builder">
    <PanelHead icon={Fingerprint} title="Blind Commit Builder">
      {left > 0n && <button className="secondary" onClick={generate} title="Generate fresh ephemeral signer and random 32-byte salt"><RefreshCw size={14}/> New key</button>}
    </PanelHead>
    <div className="pad stack">
      {left > 0n ? <>
        <div className="split inputs">
          <div><label htmlFor="amount">Deposit amount</label>
            <div className="control">
              <input id="amount" inputMode="decimal" maxLength={22} value={amount} onChange={e => setAmount(e.target.value)} aria-invalid={!!error}/>
              <span className="unit"><ChainIcon/>BNB</span>
            </div>
          </div>
          <div><label>Target chain</label><Network chain={chain} onChain={onChain}/></div>
        </div>
        {error && <div className="error" role="alert">{error} <button className="text" onClick={() => setAmount(formatEther(left))}>Use remaining</button></div>}
        <div className="split views">
          <div className="bay public">
            <h3><Eye size={16}/>Public mempool view</h3>
            <code>commit(bytes32 commitment)</code>
            {draft ? <CopyValue label="commitment" value={draft.commitment}/> : <p>Waiting for a valid amount.</p>}
            <div className="value"><span>msg.value</span> {draft ? formatEther(draft.amountWei) : '—'} BNB</div>
          </div>
          <div className="bay private">
            <h3><LockKeyhole size={15}/>Private contributor secret</h3>
            <span>Stealth signer</span><CopyValue label="stealth signer" value={signer.stealthSigner}/>
            <span>Random salt</span><CopyValue label="random salt" value={signer.salt}/>
          </div>
        </div>
        <p className="note"><KeyRound size={15}/>Phase 1 shows the funder, commitment and BNB value. The signer and future claim wallet stay hidden.</p>
        <button className="primary" disabled={!draft} onClick={commit}><Layers size={17}/>Add Blind Commit to Live Pool<ArrowRight size={16}/></button>
      </> : <div className="reveal bay">
        <span className="verified"><CircleCheck size={16}/> 10 BNB target reached</span>
        <h2>{revealed ? 'Ready for Flap launch' : 'Reveal window open'}</h2>
        <p>Anyone can relay a reveal for six hours. The signer and salt become public with the commit ID. Full reveal triggers <code>launchTaxTokenV2()</code> on-chain.</p>
        {entries.map((entry, i) => <div className="record" key={entry.commitment}>
          <div>#{i} · {formatEther(entry.amountWei)} BNB<CopyValue label={'commitment ' + i} value={entry.commitment}/></div>
          <button className="secondary" disabled={entry.revealed} onClick={() => reveal(i)}>{entry.revealed ? <><Check size={14}/> Revealed</> : 'Relay reveal'}</button>
        </div>)}
        <p>After the deadline, anyone can call <code>finalizeLaunchAfterRevealDeadline()</code> with at least 1 BNB revealed. Unrevealed deposits can be refunded after launch or if less than 1 BNB was revealed.</p>
      </div>}
      <div className="pool">
        <div className="row"><span>Local pool · {entries.length} {entries.length === 1 ? 'commit' : 'commits'}</span><strong>{formatEther(total)} / 10 BNB</strong></div>
        <progress value={progress} max="100" aria-label="Pool funded"/>
        <div className="row"><span>Simulation only · No transaction sent</span>
          {entries.length > 0 && <button className="text" onClick={() => {setEntries([]); setAmount('3.0')}}><RotateCcw size={13}/>Reset pool</button>}
        </div>
      </div>
      <details><summary>SealedCrowdLauncher.commit · Test address</summary>
        <div className="bay"><CopyValue label="launcher address" value={launcherAddress}/>Commitments use the local test address. Reloading discards all keys and deposits.</div>
      </details>
      {entries.length > 0 && left > 0n && <details><summary>View local commitments</summary>{entries.map((entry, i) => <div className="bay" key={entry.commitment}>#{i} · {formatEther(entry.amountWei)} BNB<CopyValue label={'commitment ' + i} value={entry.commitment}/></div>)}</details>}
    </div>
  </section>
}

export function CommitStudio(props: Props) {
  return <div className="studio"><Miner/><Builder {...props}/></div>
}
