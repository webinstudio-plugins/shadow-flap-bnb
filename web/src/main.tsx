import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Activity, Blocks, Box, CheckCheck, ClipboardCheck, Coins, Cuboid, Fingerprint, ShieldCheck } from 'lucide-react'
import gsap from 'gsap'
import { createEphemeralStealthKey, fetchLiveFlapPortalState, FORK_VERIFIED_EVIDENCE } from './lib/shadowFlapEngine'
import { chains, Network, number, type Chain, type Telemetry } from './ui'
import { CommitStudio, type Entry } from './CommitStudio'
import { ClaimLab } from './ClaimLab'
import { Audit, Portal } from './Evidence'
import './style.css'

const tabs = [
  ['commit', 'Blind Commit & Salt Miner', 'Commit', 'Blind Commit & 0x7777 Salt Miner'],
  ['stealth', 'Stealth Claim & MEV Lab', 'Claim', 'EIP-712 Stealth Claim & MEV Front-Run Lab'],
  ['portal', 'Portal & Architecture', 'Portal', 'Live Flap Portal Telemetry & Architecture'],
  ['audit', 'Fork Audit & Checklist', 'Audit', '10/10 Live Fork Audit Proof & Checklist'],
] as const
const icons = [Fingerprint, ShieldCheck, Blocks, ClipboardCheck]
const evidence = FORK_VERIFIED_EVIDENCE
const passes = evidence.testsPassed + '/' + (evidence.bscMainnetTests.length + evidence.bscTestnetTests.length)

function usePortal(chain: Chain, comparing: boolean) {
  const [data, setData] = useState<Telemetry>({})
  const [revision, setRevision] = useState(0)
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    let current = true
    async function read() {
      setBusy(true)
      await Promise.all((comparing ? chains : [chain]).map(async id => {
        const result = await fetchLiveFlapPortalState(id)
        if (current) setData(old => ({...old, [id]: result}))
      }))
      if (current) setBusy(false)
    }
    read()
    const timer = setInterval(() => { if (!document.hidden) read() }, 30000)
    return () => { current = false; clearInterval(timer) }
  }, [chain, comparing, revision])
  return {data, busy, refresh: () => setRevision(value => value + 1)}
}

function Hero({state}: {state: Telemetry[Chain]}) {
  const fallback = state ? 'Offline' : 'Reading…'
  return <>
    <section className="hero appear">
      <div className="art" aria-hidden="true"><img src="/forge.png" alt=""/></div>
      <div className="pitch">
        <div className="eyebrow"><i/>BNB Privacy Hackathon <b>·</b> Flap Pool Launch Track <span>(pl-v1)</span> <b>·</b> Live Fork Verified</div>
        <h1>Blind commit-reveal fair launches<br className="wide-break"/> &amp; <em>stealth tax claims</em> on Flap.</h1>
        <p>Keep MEV snipers and copy-traders from following your funding wallet into token allocations and ongoing V2 tax dividends.</p>
      </div>
    </section>
    <section className="telemetry appear" aria-label="Chain telemetry">
      <div><Cuboid/><div><span>Portal version</span><strong>{state?.live ? state.portalVersion : fallback} {state?.live && <small className="live"><i/>Live</small>}</strong></div></div>
      <div><Coins/><div><span>Salt_lock_fee</span><strong>{state?.live ? <>{state.saltLockFeeBnb} <small>BNB</small></> : fallback}</strong></div></div>
      <div><Activity/><div><span>Block &amp; gas</span><strong>{state?.live ? <>{number(state.blockNumber)} <b>·</b> <small className="gas">{state.gasPriceGwei} <small>Gwei</small></small></> : fallback}</strong></div></div>
      <div><ShieldCheck/><div><span>Fork verification</span><strong className="green">{passes} PASS <small>5 Mainnet <b>+</b> 5 Testnet</small></strong></div></div>
    </section>
  </>
}

function App() {
  const [tab, setTab] = useState(0)
  const [chain, setChain] = useState<Chain>(56)
  const [key, setKey] = useState(() => createEphemeralStealthKey('Contributor'))
  const [pools, setPools] = useState<Record<Chain, Entry[]>>({56: [], 97: []})
  const portal = usePortal(chain, tab === 2)
  const state = portal.data[chain]
  const entries = pools[chain]
  const nav = useRef<HTMLDivElement>(null)
  const active = tabs[tab][0]

  useLayoutEffect(() => {
    const motion = gsap.matchMedia()
    motion.add('(prefers-reduced-motion: no-preference)', () => {
      gsap.fromTo('.appear', {opacity: 0, y: 10}, {opacity: 1, y: 0, duration: .44, stagger: .055, ease: 'power2.out', clearProps: 'transform,opacity'})
    })
    return () => motion.revert()
  }, [])
  useLayoutEffect(() => {
    const motion = gsap.matchMedia()
    motion.add('(prefers-reduced-motion: no-preference)', () => {
      const panel = '#panel-' + active
      gsap.fromTo(panel, {opacity: 0, y: 8}, {opacity: 1, y: 0, duration: .32, clearProps: 'transform,opacity'})
      const badges = document.querySelectorAll(panel + ' .pulse')
      if (badges.length) gsap.fromTo(badges, {opacity: .8}, {opacity: 1, duration: 1.6, yoyo: true, repeat: -1, ease: 'sine.inOut'})
    })
    return () => motion.revert()
  }, [active])

  function switchTab(index: number) {
    setTab(index)
    if (nav.current && nav.current.getBoundingClientRect().top < 80) nav.current.scrollIntoView({block:'start'})
  }
  const network = {chain, onChain: setChain}
  return <>
    <header><div className="wrap bar">
      <a className="brand" href="#top" onClick={() => setTab(0)}><img src="/mark.svg" alt=""/><span>Shadow<em>Flap</em></span></a>
      <button className="portal-status" onClick={() => switchTab(2)} title="View live Portal version and SALT_LOCK_FEE">
        <i className={state?.live ? 'led' : 'led waiting'}/>Flap Portal {state?.live ? <>{state.portalVersion}<b>·</b> {state.saltLockFeeBnb} BNB</> : state ? 'offline' : 'syncing'}
      </button>
      <button className="fork-link" onClick={() => switchTab(3)}><CheckCheck size={17}/>{passes} Live Fork Tests PASS</button>
      <Network {...network} header/>
    </div></header>
    <main className="wrap">
      <Hero state={state}/>
      <div role="tablist" className="tabs appear" aria-label="ShadowFlap studio" ref={nav} onKeyDown={e => {
        const next = ({ArrowLeft: (tab + 3) % 4, ArrowRight: (tab + 1) % 4, Home: 0, End: 3} as Record<string, number>)[e.key]
        if (next !== undefined) { e.preventDefault(); switchTab(next); document.getElementById('tab-' + tabs[next][0])?.focus() }
      }}>
        {tabs.map(([id, label, short, full], index) => {
          const Icon = icons[index]
          return <button key={id} id={'tab-' + id} role="tab" aria-label={'0' + (index+1) + ' · ' + full} aria-selected={tab === index} aria-controls={'panel-' + id} tabIndex={tab === index ? 0 : -1} onClick={() => switchTab(index)}>
            <Icon size={18}/> <span className="tab-num">0{index+1}</span><span className="long">{label}</span><span className="short">{short}</span>
          </button>
        })}
      </div>
      {tabs.map(([id], index) => <div key={id} id={'panel-' + id} role="tabpanel" aria-labelledby={'tab-' + id} hidden={tab !== index}>
        {index === 0 && <CommitStudio {...network} signer={key} entries={entries} setEntries={updated => setPools(old => ({...old, [chain]: updated}))} generate={() => setKey(createEphemeralStealthKey('Contributor'))}/>}
        {index === 1 && <ClaimLab key={chain + key.stealthSigner + entries.length} chain={chain} signer={key} entries={entries}/>}
        {index === 2 && <Portal {...portal}/>}
        {index === 3 && <Audit/>}
      </div>)}
      <footer><Box size={15}/> ShadowFlap · pl-v1 <span>Local simulation · Live Portal reads · No funds transferred</span></footer>
    </main>
  </>
}

createRoot(document.getElementById('root')!).render(<App/>)
