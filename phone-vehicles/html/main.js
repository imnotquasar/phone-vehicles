// =========================================================================
//  AutoMarket · bridge boot. Wires the phone SDK (QSPhoneBridge) so the app
//  can call api.showToastNotification, api.openTextPrompt, gallery, etc.
// =========================================================================

const APP_ID = 'phone_vehicles'

window.phoneBridgeApi = null
window.phoneBridgeRuntime = null

async function applyPhoneTheme() {
    const api = window.phoneBridgeApi
    if (!api || typeof api.getThemeMode !== 'function') return
    try {
        const theme = await api.getThemeMode()
        const mode = theme && theme.mode === 'dark' ? 'dark' : 'light'
        document.documentElement.setAttribute('data-theme', mode)
    } catch (_) { /* ignore */ }
}

window.addEventListener('load', () => {
    document.body.style.visibility = 'visible'
    document.body.style.display = 'block'
    if (!window.invokeNative) {
        document.documentElement.setAttribute('data-theme', 'dark')
    }
})

window.addEventListener('load', () => {
    const boot = async () => {
        await (window.__qsBridgeReady || Promise.resolve())
        if (!window.QSPhoneBridge || typeof window.QSPhoneBridge.create !== 'function') {
            throw new Error('qs_bridge_sdk_missing')
        }
        const runtime = window.QSPhoneBridge.create({
            appId: APP_ID,
            targetWindow: window.parent,
            targetOrigin: '*',
            requestTimeoutMs: 7000,
        })
        window.phoneBridgeApi = runtime.api
        window.phoneBridgeRuntime = runtime

        await applyPhoneTheme()

        runtime.bridge.onReady(async () => {
            await applyPhoneTheme()
            if (typeof window.AutoMarket?.onBridgeReady === 'function') {
                window.AutoMarket.onBridgeReady()
            }
        })

        runtime.bridge.onEvent(async (eventName, payload) => {
            if (eventName === 'phone.theme.changed') {
                const mode = payload && payload.mode === 'dark' ? 'dark' : 'light'
                document.documentElement.setAttribute('data-theme', mode)
                return
            }
            if (eventName === 'app:opened' && payload && payload.appId === APP_ID) {
                await applyPhoneTheme()
                if (typeof window.AutoMarket?.onAppOpened === 'function') {
                    window.AutoMarket.onAppOpened()
                }
            }
        })

        if (typeof window.AutoMarket?.start === 'function') {
            window.AutoMarket.start()
        }
    }

    void boot().catch((err) => {
        console.error('[phone-vehicles]', err)
        if (typeof window.AutoMarket?.start === 'function') {
            window.AutoMarket.start({ offline: true })
        }
    })
})
