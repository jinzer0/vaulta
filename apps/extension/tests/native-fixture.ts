type NativeMessage = { op: string; lifetime?: boolean }
type Listener<T> = (value: T) => void

export type NativeFixture<T extends NativeMessage = NativeMessage> = {
  reply: (host: string, request: T) => unknown
  oneShots?: { host: string; request: T }[]
  ports?: { host: string; requests: T[]; disconnected: boolean }[]
}

type NativePort<T> = {
  onMessage: {
    addListener: (listener: Listener<unknown>) => void
    removeListener: (listener: Listener<unknown>) => void
  }
  onDisconnect: {
    addListener: (listener: Listener<NativePort<T>>) => void
    removeListener: (listener: Listener<NativePort<T>>) => void
  }
  postMessage: (request: T) => void
  disconnect: () => void
}

// Self-contained so Playwright can install it directly in an extension worker.
export function installNativeFixture<T extends NativeMessage>(
  scope = globalThis as unknown as {
    chrome: {
      runtime: {
        sendNativeMessage?: (host: string, request: T) => Promise<unknown>
        connectNative?: (host: string) => NativePort<T>
      }
    }
    nativeFixture: NativeFixture<T>
  },
) {
  const { runtime } = scope.chrome
  const { reply, oneShots, ports } = scope.nativeFixture
  runtime.sendNativeMessage = async (host, request) => {
    oneShots?.push({ host, request })
    if (request.lifetime !== undefined) throw Error('One-shot requests cannot set lifetime')
    return reply(host, request)
  }
  runtime.connectNative = (host) => {
    const trace = { host, requests: [] as T[], disconnected: false }
    ports?.push(trace)
    const messages = new Set<Listener<unknown>>()
    const disconnects = new Set<Listener<NativePort<T>>>()
    let open = true
    const port: NativePort<T> = {
      onMessage: {
        addListener: (listener) => messages.add(listener),
        removeListener: (listener) => messages.delete(listener),
      },
      onDisconnect: {
        addListener: (listener) => disconnects.add(listener),
        removeListener: (listener) => disconnects.delete(listener),
      },
      postMessage(request) {
        if (!open) throw Error('Native port is disconnected')
        trace.requests.push(request)
        if (trace.requests.length !== 1 || request.lifetime !== true)
          throw Error('Expected one native request with lifetime enabled')
        void Promise.resolve()
          .then(() => open && reply(host, request))
          .then(
            (response) => {
              if (open) for (const listener of messages) listener(response)
            },
            () => {
              if (!open) return
              open = false
              for (const listener of disconnects) listener(port)
            },
          )
      },
      disconnect() {
        open = false
        trace.disconnected = true
      },
    }
    return port
  }
}
