import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.tsx'
import SpikeReader from './spike/SpikeReader.tsx'

// Spike route (S0.3.2): the Readium reader against the Go server's RWPM harness.
const Root = location.pathname.startsWith('/spike/reader') ? SpikeReader : App

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <Root />
  </StrictMode>,
)
