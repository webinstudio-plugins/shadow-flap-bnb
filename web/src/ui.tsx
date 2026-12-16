import { Fragment, useState, type ReactNode } from 'react'
import { Check, ChevronDown, Copy, type LucideIcon } from 'lucide-react'
import type { LiveFlapPortalTelemetry } from './lib/shadowFlapEngine'

export type Chain = 56 | 97
export type Telemetry = Partial<Record<Chain, LiveFlapPortalTelemetry>>
export const chains = [56, 97] as const
// These are the verifying contracts used in shadowFlap.test.ts, for local signing only.
export const launcherAddress = '0x2e234DAe75C793f67A35089C9d99245E1C58470b'
export const vaultAddress = '0x5615dEB798BB3E4dFa0139dFa1b3D433Cc23b72f'
export const number = (value: number) => value.toLocaleString('en-US')

export function ChainIcon() {
  return <svg aria-hidden="true" viewBox="0 0 24 24" width="19" height="19" fill="#f5b722">
    <path d="m12 0 7 7-2.6 2.6L12 5.2 7.6 9.6 5 7zm0 24 7-7-2.6-2.6-4.4 4.4-4.4-4.4L5 17zM0 12l2.7-2.7 2.7 2.7-2.7 2.7zm18.6 0 2.7-2.7L24 12l-2.7 2.7zm-10 0L12 8.6l3.4 3.4-3.4 3.4z"/>
  </svg>
}

export type NetworkProps = {chain: Chain, onChain: (chain: Chain) => void}

export function Network({chain, onChain, header}: NetworkProps & {header?: boolean}) {
  return <span className="network control">
    <ChainIcon/> {chain === 56 ? 'BNB Chain' : 'BNB Testnet'} <span className="chain-id">{chain}</span>
    <ChevronDown size={15}/>
    <select aria-label={header ? 'Active network' : 'Target chain'} value={chain} onChange={e => onChain(Number(e.target.value) as Chain)}>
      <option value="56">BNB Chain 56</option>
      <option value="97">BNB Testnet 97</option>
    </select>
  </span>
}

export function CopyValue({value, label, children}: {value: string, label: string, children?: ReactNode}) {
  const [status, setStatus] = useState('')
  async function copy() {
    try {
      await navigator.clipboard.writeText(value)
      setStatus('Copied')
    } catch {
      setStatus('Select to copy')
    }
    setTimeout(() => setStatus(''), 1800)
  }
  return <div className="copy">
    <code>{children ?? (value.startsWith('0x') ? value.match(/.{1,33}/g)?.map((part, i) =>
      <Fragment key={i}>{i > 0 && <wbr/>}{part}</Fragment>) : value)}</code>
    <button className="bare" type="button" title={'Copy ' + label} aria-label={'Copy ' + label} onClick={copy}>
      {status === 'Copied' ? <Check size={15}/> : <Copy size={15}/>}
      {status && <span role="status">{status}</span>}
    </button>
  </div>
}

export function PanelHead({icon: Icon, title, children}: {icon: LucideIcon, title: ReactNode, children?: ReactNode}) {
  return <div className="panel-head">
    <span className="icon-box"><Icon size={21} strokeWidth={1.8}/></span>
    <h2>{title}</h2>{children}
  </div>
}
