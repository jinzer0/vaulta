import { resolve } from 'node:path'
import { defineConfig } from 'wxt'
export default defineConfig({
  modules: ['@wxt-dev/module-react'],
  hooks: {
    'build:publicAssets': (wxt, files) => {
      files.push({ absoluteSrc: resolve(wxt.config.root, '../../LICENSE'), relativeDest: 'LICENSE' })
    },
  },
  manifestVersion: 3,
  manifest: ({ browser }) => ({
    name: 'Vaulta',
    description: 'Use your paired local Vaulta session on an approved HTTPS page.',
    permissions: ['activeTab', 'scripting', 'storage', 'nativeMessaging', 'contextMenus'],
    optional_permissions: ['webRequest', 'webRequestAuthProvider'],
    commands: { _execute_action: { suggested_key: { default: 'Alt+Shift+L' } } },
    ...(browser === 'firefox'
      ? {
          browser_specific_settings: {
            gecko: {
              id: 'vaulta@vaulta.local',
              strict_min_version: '140.0',
              // The native vault receives the site origin, login credentials, and
              // account display names during passkey registration.
              data_collection_permissions: {
                required: ['authenticationInfo', 'browsingActivity', 'personallyIdentifyingInfo'],
              },
            },
          },
        }
      : {
          key: 'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAoTfi9XfYLsmvP5+/mZe0GCvQNl4pEdrwDitT3CNr83bh/wTvIfW4kZj+16F/+UqJJADfXFlAKnstY9oFnGvAvsU9Gb6G/XgYVGZstPIX5eOR0DUGk60dPvMaGRfJ1JeZKj0WcM57WL9/qeq+byLUQxMELOJX9Y4eXA+SgrqX4KUy25Zh5ULzqvvGzjoVgsm3S0MsxFr9TUNAX4tCk/ca/gU7tz/xtg+aYtYYXoGhnelYzWhtls0jzw6Ble3zLCaZ2EhzKoSV0yIx/Wu15/LD3Enf3OlO5vaf1Kpdvx9kZHqExcxMbh1OJ07xY8N3bzpuknAs0qxnskQNvyRip2IygwIDAQAB',
        }),
  }),
})
