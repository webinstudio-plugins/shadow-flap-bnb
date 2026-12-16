import { mineFlapVanitySalt } from './lib/shadowFlapEngine'

self.onmessage = ({data}: MessageEvent<string>) => {
  try {
    self.postMessage({result: mineFlapVanitySalt(data)})
  } catch (error) {
    self.postMessage({error: error instanceof Error ? error.message : 'Mining failed'})
  }
}
