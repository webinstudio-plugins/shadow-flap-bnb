import { Activity, ArrowRight, Blocks, CheckCircle2, ClipboardCheck, Fingerprint, Network, Radio, RefreshCw, ShieldCheck, Terminal } from 'lucide-react'
import { FLAP_PORTAL_ADDRESS, FLAP_TOKEN_IMPL_ADDRESS, FLAP_MAINNET_GUARDIAN, FLAP_TESTNET_GUARDIAN, FORK_VERIFIED_EVIDENCE as evidence } from './lib/shadowFlapEngine'
import { chains, CopyValue, PanelHead, number, type Telemetry } from './ui'

const contracts = [
  ['SealedCrowdLauncher', 'LauncherBase · IStrategy', 'Collects commitments, seeds the V2 pool and distributes the 50% reserve.'],
  ['SealedCrowdLauncherFactory', 'LauncherFactoryBase', 'Validates launch parameters and deploys deterministic Beacon proxies.'],
  ['StealthClaimVault', 'DirectLaunchVaultBase', 'Accounts for native BNB revenue and pays signed contributor claims.'],
  ['StealthClaimVaultFactory', 'DirectLaunchVaultFactoryBase', 'Requires the paired launcher and an 8,000 bps vault slot.'],
]

export function Portal({data, busy, refresh}: {data: Telemetry, busy: boolean, refresh: () => void}) {
  return <div className="stack">
    <section className="plate">
      <PanelHead icon={Radio} title="Live Flap Portal">
        <button className="secondary" disabled={busy} onClick={refresh}><RefreshCw size={14} className={busy ? 'spin' : ''}/>Refresh Live RPC</button>
      </PanelHead>
      <div className="pad stack">
        <CopyValue value={FLAP_PORTAL_ADDRESS} label="Direct Launch Portal"/>
        <div className="split">
          {chains.map(id => {
            const s = data[id]
            return <div className="bay rpc stack" key={id}>
              <div className="row"><h2>{id === 56 ? 'BNB Chain Mainnet' : 'BNB Testnet'} · {id}</h2>
                <span className={s?.live ? 'live' : 'tag'}><i/>{s?.live ? 'Live' : !s || busy ? 'Syncing' : 'Offline'}</span>
              </div>
              {s?.live ? <dl>
                <dt>Block number</dt><dd>{number(s.blockNumber)}</dd>
                <dt>Gas price</dt><dd>{s.gasPriceGwei} Gwei</dd>
                <dt>version()</dt><dd>{s.portalVersion}</dd>
                <dt>SALT_LOCK_FEE()</dt><dd>{s.saltLockFeeBnb} BNB</dd>
                <dt>featureFlags()</dt><dd>{s.featureFlags.toString()}</dd>
                <dt>creationPaused</dt><dd className={s.creationPaused ? 'amber' : 'green'}>{String(s.creationPaused)}</dd>
              </dl> : <p>{!s || busy ? 'Reading live Portal state…' : 'RPC unavailable. Refresh to retry.'}</p>}
              {s && <p className="note">{new URL(s.rpcEndpoint).hostname} · {new Date(s.fetchedAt).toLocaleTimeString()}</p>}
              <span>Flap Guardian</span>
              <CopyValue value={id === 56 ? FLAP_MAINNET_GUARDIAN : FLAP_TESTNET_GUARDIAN} label={'Guardian ' + id}/>
            </div>
          })}
        </div>
        <span>Tax token implementation · EIP-1167</span>
        <CopyValue label="token implementation" value={FLAP_TOKEN_IMPL_ADDRESS}/>
      </div>
    </section>
    <section className="plate">
      <PanelHead icon={Network} title="Launch pipeline"><span className="tag">{evidence.specVersion}</span></PanelHead>
      <div className="pad stack">
        <div className="pipeline">
          <div><Fingerprint/><h3>01 · Blind commit</h3><p>Submit a hash and BNB. The signer and salt stay private during funding.</p></div>
          <ArrowRight/>
          <div><Blocks/><h3>02 · Reveal & launch</h3><p>Anyone can relay the reveal. The launcher calls Flap’s <code>launchTaxTokenV2()</code>.</p></div>
          <ArrowRight/>
          <div><ShieldCheck/><h3>03 · Gasless claims</h3><p>Sign EIP-712 claims for reserved tokens and ongoing V2 tax dividends.</p></div>
        </div>
        <div className="table">
          {contracts.map(([name, base, role]) => <div key={name}><code>{name}</code><code>{base}</code><p>{role}</p></div>)}
        </div>
        <p>Both factories restrict Beacon upgrades to <code>onlyGuardian</code>. The vault factory reports <code>factorySpecVersion() == "pl-v1"</code>. The canonical interfaces in <code>src/flap/</code> remain unchanged.</p>
      </div>
    </section>
  </div>
}

const checklist = [
  ['Hub deploys and initializes a vault', '01, 05', 'Verified paired factory, launcher, creator, and deterministic Beacon proxy on live BSC & Testnet forks.'],
  ['Non-Hub newVault call reverts', '05', 'Direct non-Hub call to StealthClaimVaultFactory.newVault() reverts via onlyHub modifier.'],
  ['Reject invalid launch inputs', '03, 05', 'Rejects unregistered launchers, out-of-range contributorBps before proxy deploy, and non-native ERC20 quotes.'],
  ['Credit native receive() revenue', '01, 05', 'Verified both live PancakeSwap V2 tax dispatch and direct native BNB transfers into receive().'],
  ['Spurious sync() / ping idempotence', '05', 'Native BNB vault rejects ERC20 quotes; spurious second sync() leaves totalRevenue unchanged (credited once).'],
  ['Account for every outflow', '01, 05', 'Balance-delta accounting (balance + totalPaid) prevents double-counting across tips, net payouts, and creator claims.'],
  ['Gate claims and verify payouts', '01, 02, 04', 'Blocks attacker recipient redirect and signature replay; verifies exact payouts, partial reveal, and refunds.'],
  ['Guardian Beacon upgrades & state survival', '03, 05', 'Non-guardian reverts; Guardian upgrades both Beacons live while revenue, allocations, and post-upgrade claims survive intact.'],
  ['Hub-only reserve distribution', '01, 05', 'Direct non-Hub initializeDistribution() reverts; Hub pulls exact 50% reserved supply cleanly.'],
]
const command = `export BSC_RPC_URL="https://bsc-rpc.publicnode.com"
export BSC_TESTNET_RPC_URL="https://bsc-testnet-rpc.publicnode.com"
forge test --match-path "test/shadow-flap/*.fork.t.sol" -vv`

export function Audit() {
  return <div className="stack">
    <section className="plate">
      <PanelHead icon={ShieldCheck} title="Live Fork Audit Proof"><span className="verified">{evidence.testsPassed}/10 PASS</span></PanelHead>
      <div className="pad stack">
        <p>Recorded Foundry results · {evidence.suitesPassed} suites · {evidence.testsFailed} failed · 0 skipped · 0 mocked Portal calls</p>
        <div className="split">
          {[evidence.bscMainnetTests, evidence.bscTestnetTests].map((tests, i) => <div className="bay suite" key={i}>
            <div className="row"><h2>{i ? 'BNB Testnet' : 'BNB Chain Mainnet'}</h2><span className="verified"><CheckCircle2 size={15}/>{tests.length}/5 PASS</span></div>
            {tests.map(test => <code key={test}>{test}</code>)}
          </div>)}
        </div>
        <div className="notice"><Activity size={18}/><p>The browser computes commitments and signatures locally and reads the Portal via <code>eth_call</code>. Foundry runs on chain forks with factory permissions granted inside the fork. Mainnet launches still require Flap audit and Guardian enablement.</p></div>
      </div>
    </section>
    <section className="plate">
      <PanelHead icon={ClipboardCheck} title="Flap pre-audit checklist"><span className="tag">9 items</span></PanelHead>
      <div className="pad table checklist">
        {checklist.map(([item, test, description], index) => <div key={item}>
          <strong>0{index + 1} · {item}</strong><code>{/^\d/.test(test) ? 'Test ' : ''}{test}</code><p>{description}</p>
        </div>)}
      </div>
    </section>
    <section className="plate">
      <PanelHead icon={Terminal} title="Reproduce both suites"/>
      <div className="pad stack">
        <p>Run in Bash from the repository root with Foundry and submodules installed. Missing RPC variables cause the relevant suite to skip.</p>
        <div className="bay command"><CopyValue value={command} label="fork commands"/></div>
      </div>
    </section>
  </div>
}
