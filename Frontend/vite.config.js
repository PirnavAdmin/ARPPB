import https from 'node:https'
import react from '@vitejs/plugin-react'
import { defineConfig, loadEnv } from 'vite'
import tailwindcss from '@tailwindcss/vite'

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '')

  const commonApiBaseUrl = (
    env.VITE_API_BASE_URL ||
    'https://siesta-studied-hyphen.ngrok-free.dev'
  ).replace(/\/+$/, '')

  // Disable keepAlive on the proxy HTTPS agent to prevent Node 19+/20+/22+
  // from reusing stale/closing ngrok TLS sockets (which causes "Error: socket hang up").
  const proxyHttpsAgent = new https.Agent({
    keepAlive: false,
    rejectUnauthorized: false,
  })

  const buildProxyErrorPayload = (err, targetUrl) => {
    const code = err?.code || 'PROXY_ERROR'
    if (code === 'ECONNREFUSED') {
      return {
        statusCode: 503,
        body: {
          success: false,
          message: `Cannot connect to the backend API server (${targetUrl}). Please ensure the backend service is running.`,
          code,
        },
      }
    }
    if (code === 'ENOTFOUND' || code === 'EAI_AGAIN') {
      return {
        statusCode: 502,
        body: {
          success: false,
          message: `Unable to resolve backend API host (${targetUrl}). Check your network connection and API configuration.`,
          code,
        },
      }
    }
    if (code === 'ETIMEDOUT' || code === 'ESOCKETTIMEDOUT') {
      return {
        statusCode: 504,
        body: {
          success: false,
          message: 'The backend API server timed out while responding. Please try again.',
          code,
        },
      }
    }
    return {
      statusCode: 502,
      body: {
        success: false,
        message: 'Temporary connection issue with the backend API server. Please try again.',
        code,
      },
    }
  }

  const configureProxy = (proxy) => {
    process.nextTick(() => {
      proxy.removeAllListeners('error')
      proxy.on('error', (err, _req, res) => {
        if (res && !res.headersSent && typeof res.writeHead === 'function') {
          const { statusCode, body } = buildProxyErrorPayload(err, commonApiBaseUrl)
          res.writeHead(statusCode, { 'Content-Type': 'application/json' })
          res.end(JSON.stringify(body))
        }
      })
    })
  }

  const isHttpsTarget = commonApiBaseUrl.startsWith('https://')
  const isNgrokTarget = commonApiBaseUrl.includes('ngrok')
  const proxyHeaders = isNgrokTarget
    ? { 'ngrok-skip-browser-warning': 'true', Connection: 'close' }
    : {}

  const apiProxyConfig = {
    '/api/vendor-profile': {
      target: commonApiBaseUrl,
      changeOrigin: true,
      secure: false,
      ...(isHttpsTarget ? { agent: proxyHttpsAgent } : {}),
      timeout: 60000,
      proxyTimeout: 60000,
      rewrite: (path) => path.replace(/^\/api\/vendor-profile/, '/api/v1/vendor/profile'),
      headers: proxyHeaders,
      configure: configureProxy,
    },
    '/api': {
      target: commonApiBaseUrl,
      changeOrigin: true,
      secure: false,
      ...(isHttpsTarget ? { agent: proxyHttpsAgent } : {}),
      timeout: 60000,
      proxyTimeout: 60000,
      headers: proxyHeaders,
      configure: configureProxy,
    },
    '/hubs': {
      target: commonApiBaseUrl,
      changeOrigin: true,
      secure: false,
      ws: true,
      ...(isHttpsTarget ? { agent: proxyHttpsAgent } : {}),
      timeout: 60000,
      proxyTimeout: 60000,
      headers: proxyHeaders,
      configure: configureProxy,
    },
  }

  return {
    plugins: [react(), tailwindcss()],
    server: {
      proxy: apiProxyConfig,
    },
    preview: {
      proxy: apiProxyConfig,
    },
  }
})



