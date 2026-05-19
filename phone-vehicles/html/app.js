/* =========================================================================
   AutoMarket · SPA
   Lightweight jQuery-based single-page app for buying & selling vehicles.
   All persistence lives server-side; this file just renders + dispatches.
   ========================================================================= */

(function () {
    const State = {
        bootstrap: null,
        listings: [],
        myListings: [],
        myVehicles: [],
        currentListing: null,
        filters: { q: '', brand: '', sort: 'newest', minPrice: null, maxPrice: null },
        draft: { plate: null, photos: [], title: '', desc: '', price: '', brand: '', year: '', color: '', mileage: '', location: '', fuel: '', transmission: '' },
        view: 'market',
        gallery: 0,
    }

    function resource() {
        return (typeof window.GetParentResourceName === 'function') ? window.GetParentResourceName() : 'phone-vehicles'
    }

    /* -------------------- NUI / bridge helpers -------------------- */

    async function nui(name, payload) {
        try {
            const resp = await fetch(`https://${resource()}/${name}`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json; charset=UTF-8' },
                body: JSON.stringify(payload || {}),
            })
            return await resp.json()
        } catch (e) {
            console.error('[AutoMarket] nui error', name, e)
            return null
        }
    }

    function api() { return window.phoneBridgeApi || null }

    async function toast(title, text, type) {
        const a = api()
        if (!a || typeof a.showToastNotification !== 'function') return
        try {
            await a.showToastNotification({ title, text, closeTimeout: 3200, type })
        } catch (_) { /* ignore */ }
    }

    /* -------------------- i18n -------------------- */

    function t(key, params) {
        const dict = (State.bootstrap && State.bootstrap.locales) || {}
        const parts = String(key).split('.')
        let node = dict
        for (const p of parts) {
            if (!node || typeof node !== 'object') { node = null; break }
            node = node[p]
        }
        if (typeof node !== 'string') return key
        if (!params) return node
        return node.replace(/\{(\w+)\}/g, (_, n) => (params[n] !== undefined ? String(params[n]) : `{${n}}`))
    }

    function applyI18nIn(root) {
        const $r = root ? $(root) : $(document)
        $r.find('[data-i18n]').each(function () { this.textContent = t($(this).attr('data-i18n')) })
        $r.find('[data-i18n-attr]').each(function () {
            const spec = $(this).attr('data-i18n-attr')
            if (!spec) return
            const [attr, key] = spec.split('|')
            if (!attr || !key) return
            this.setAttribute(attr, t(key))
        })
    }

    /* -------------------- formatting -------------------- */

    function fmtMoney(n) {
        const sym = State.bootstrap?.currency?.symbol || '$'
        const num = Number(n) || 0
        return sym + num.toLocaleString(undefined, { maximumFractionDigits: 0 })
    }

    function fmtMileage(n) {
        const num = Number(n) || 0
        return num.toLocaleString() + ' km'
    }

    function fmtDate(s) {
        if (!s) return ''
        let value = s
        if (typeof value === 'string') value = value.replace(' ', 'T')
        const d = new Date(value)
        if (isNaN(d.getTime())) return String(s)
        return d.toLocaleDateString()
    }

    function initials(name) {
        if (!name) return '?'
        const parts = String(name).trim().split(/\s+/)
        return ((parts[0]?.[0] || '') + (parts[1]?.[0] || '')).toUpperCase() || '?'
    }

    function escapeAttr(value) {
        if (value === null || value === undefined) return ''
        return String(value).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]))
    }

    function photoImg(url, cls) {
        if (!url) return ''
        return `<img class="${cls || ''}" src="${escapeAttr(url)}" alt="" loading="lazy" decoding="async" referrerpolicy="no-referrer" onerror="this.style.display='none'">`
    }

    function escapeHtml(value) {
        if (value === null || value === undefined) return ''
        return String(value).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]))
    }

    /* -------------------- view router -------------------- */

    function setView(name) {
        State.view = name
        $('.am-view').removeClass('active')
        $(`.am-view[data-view="${name}"]`).addClass('active')
        $('.am-nav-btn').removeClass('active')
        $(`.am-nav-btn[data-nav="${name}"]`).addClass('active')
        $('#am-main').scrollTop(0)

        if (name === 'market') renderListings()
        else if (name === 'sell') renderSell()
        else if (name === 'mine') loadMyListings()
        else if (name === 'profile') renderProfile()
    }

    /* -------------------- bootstrap -------------------- */

    async function bootstrap() {
        const data = await nui('phone-vehicles:bootstrap', {})
        if (data && data.ok) {
            State.bootstrap = data
            applyI18nIn(document)
            populateChips()
            populateSelects()
            renderListings()
            renderProfile()
        } else {
            applyI18nIn(document)
            $('#am-listings').html(`<div class="am-empty">${t('common.error')}</div>`)
        }
    }

    /* -------------------- market view -------------------- */

    function populateChips() {
        const sorts = [
            { key: 'newest', label: t('market.sortNewest') },
            { key: 'price_asc', label: t('market.sortPriceAsc') },
            { key: 'price_desc', label: t('market.sortPriceDesc') },
            { key: 'year_desc', label: t('market.sortYearDesc') },
        ]
        const $sort = $('#am-sort-chips').empty()
        sorts.forEach((s) => {
            $sort.append(`<button class="am-chip ${State.filters.sort === s.key ? 'active' : ''}" data-sort="${s.key}">${escapeHtml(s.label)}</button>`)
        })

        const brands = State.bootstrap?.brands || []
        const $brand = $('#am-brand-chips').empty()
        $brand.append(`<button class="am-chip ${State.filters.brand === '' ? 'active' : ''}" data-brand="">${escapeHtml(t('market.allBrands'))}</button>`)
        brands.forEach((b) => {
            $brand.append(`<button class="am-chip ${State.filters.brand === b ? 'active' : ''}" data-brand="${escapeHtml(b)}">${escapeHtml(b)}</button>`)
        })
    }

    async function renderListings() {
        const $list = $('#am-listings')
        $list.html('<div class="am-skeleton"></div><div class="am-skeleton"></div>')
        const data = await nui('phone-vehicles:listings', State.filters) || []
        State.listings = Array.isArray(data) ? data : []

        $('#am-results-count').text(t('market.results', { count: State.listings.length }))

        if (!State.listings.length) {
            $list.html(`<div class="am-empty">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><path d="M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3"/><path d="M12 17h.01"/></svg>
                <div>${escapeHtml(t('market.empty'))}</div>
            </div>`)
            return
        }
        $list.empty()
        State.listings.forEach((l) => {
            try {
                $list.append(listingCardHTML(l))
            } catch (err) {
                console.error('[AutoMarket] failed to render listing', l && l.id, err)
            }
        })
    }

    function listingCardHTML(l) {
        const cover = (l.photos && l.photos[0]) || ''
        const badge = l.brand || l.model || ''
        return `
            <article class="am-card" data-id="${l.id}" data-action="open">
                <div class="am-card-photo">
                    ${photoImg(cover)}
                    ${badge ? `<span class="badge">${escapeHtml(badge)}</span>` : ''}
                    <span class="price">${escapeHtml(fmtMoney(l.price))}</span>
                </div>
                <div class="am-card-body">
                    <h4 class="am-card-title">${escapeHtml(l.title || l.model || 'Vehicle')}</h4>
                    <p class="am-card-sub">${escapeHtml(l.sellerName || t('common.anonymous'))} · ${escapeHtml(fmtDate(l.createdAt))}</p>
                    <div class="am-card-meta">
                        ${l.year ? `<span><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18"/></svg>${escapeHtml(l.year)}</span>` : ''}
                        ${l.mileage ? `<span><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/></svg>${escapeHtml(fmtMileage(l.mileage))}</span>` : ''}
                        ${l.fuel ? `<span><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M3 22V4a2 2 0 0 1 2-2h7a2 2 0 0 1 2 2v18"/><path d="M3 14h11"/><path d="M14 8h3a2 2 0 0 1 2 2v6a2 2 0 0 0 2 2v0a2 2 0 0 0 2-2V7l-3-3"/></svg>${escapeHtml(l.fuel)}</span>` : ''}
                    </div>
                </div>
            </article>`
    }

    /* -------------------- detail view -------------------- */

    async function openDetail(id) {
        setView('detail')
        const $body = $('#am-detail-body')
        $body.html('<div class="am-skeleton" style="height:200px;"></div><div class="am-skeleton" style="height:60px;"></div>')

        const l = await nui('phone-vehicles:listing', { id })
        if (!l) {
            $body.html(`<div class="am-alert error">${t('errors.listingNotFound')}</div>`)
            return
        }
        State.currentListing = l
        State.gallery = 0

        const photos = (l.photos && l.photos.length) ? l.photos : ['']
        const isOwn = State.bootstrap?.me?.identifier === l.sellerIdentifier

        $body.html(`
            <div class="am-gallery" id="am-gallery">${photoImg(photos[0])}</div>
            ${photos.length > 1 ? `<div class="am-gallery-strip" id="am-strip">${photos.map((p, i) => `<div class="thumb ${i === 0 ? 'active' : ''}" data-i="${i}">${photoImg(p)}</div>`).join('')}</div>` : ''}
            <div class="am-section">
                <h3>${escapeHtml(l.title || l.model || 'Vehicle')}</h3>
                <p style="font-size:18px;font-weight:800;background:var(--am-accent-grad);-webkit-background-clip:text;background-clip:text;color:transparent;">${escapeHtml(fmtMoney(l.price))}</p>
            </div>
            <div class="am-section">
                <h3 data-i18n="detail.description">Description</h3>
                <p>${escapeHtml(l.description || '—')}</p>
            </div>
            <div class="am-section">
                <h3 data-i18n="detail.specs">Specs</h3>
                <div class="am-specs">
                    ${specRow('detail.brand', l.brand || '—')}
                    ${specRow('detail.model', l.model || '—')}
                    ${specRow('detail.year', l.year || '—')}
                    ${specRow('detail.mileage', l.mileage ? fmtMileage(l.mileage) : '—')}
                    ${specRow('detail.color', l.color || '—')}
                    ${specRow('detail.fuel', l.fuel || '—')}
                    ${specRow('detail.transmission', l.transmission || '—')}
                    ${specRow('detail.plate', l.plate || '—')}
                    ${specRow('detail.location', l.location || '—')}
                    ${specRow('detail.listed', fmtDate(l.createdAt))}
                </div>
            </div>
            <div class="am-section">
                <h3 data-i18n="detail.seller">Seller</h3>
                <div class="am-seller">
                    <div class="am-seller-avatar">
                        ${l.sellerAvatar ? photoImg(l.sellerAvatar) : `<span>${escapeHtml(initials(l.sellerName))}</span>`}
                    </div>
                    <div class="am-seller-info">
                        <span class="name">${escapeHtml(l.sellerName || t('common.anonymous'))}</span>
                        <span class="num">${escapeHtml(l.sellerPhone || '—')}</span>
                    </div>
                </div>
            </div>
            ${isOwn ? `<div class="am-alert info">${t('market.cannotBuyOwn')}</div>` : ''}
            <div class="am-actions">
                <button class="am-btn-icon" id="am-call-seller" title="${escapeHtml(t('market.contactSeller'))}" ${!l.sellerPhone ? 'disabled' : ''}>
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.86 19.86 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6A19.86 19.86 0 0 1 2.12 4.18 2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72c.13.96.36 1.9.7 2.8a2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.28-1.27a2 2 0 0 1 2.11-.45c.9.34 1.84.57 2.8.7A2 2 0 0 1 22 16.92z"/></svg>
                </button>
                <button class="am-btn am-btn-primary" id="am-buy"${isOwn ? ' style="opacity:0.55;"' : ''}>
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12l5 5L20 7"/></svg>
                    <span>${escapeHtml(t('market.buyNow'))} · ${escapeHtml(fmtMoney(l.price))}</span>
                </button>
            </div>
        `)
        applyI18nIn($body)
    }

    function specRow(labelKey, value) {
        return `<div class="am-spec-row"><span class="k">${escapeHtml(t(labelKey))}</span><span class="v">${escapeHtml(value)}</span></div>`
    }

    async function buyCurrent() {
        const l = State.currentListing
        if (!l) return
        if (State.bootstrap?.me?.identifier && State.bootstrap.me.identifier === l.sellerIdentifier) {
            await toast(t('common.error'), t('market.cannotBuyOwn'))
            return
        }
        const a = api()
        if (a && typeof a.openOptionPicker === 'function') {
            const ans = await a.openOptionPicker({
                title: t('market.confirmBuy', { model: l.model || '', price: fmtMoney(l.price) }),
                options: [
                    { key: 'yes', label: t('market.confirmBuyYes') },
                    { key: 'no', label: t('market.confirmBuyNo') },
                ],
            }).catch(() => null)
            if (!ans || ans.key !== 'yes') return
        } else {
            if (!confirm(t('market.confirmBuy', { model: l.model || '', price: fmtMoney(l.price) }))) return
        }

        const result = await nui('phone-vehicles:buy', { id: l.id })
        if (result && result.ok) {
            await toast(t('market.boughtTitle'), t('market.boughtBody'))
            setView('market')
            renderProfile()
        } else {
            await toast(t('common.error'), errorMessage(result && result.error))
        }
    }

    async function callSeller() {
        const phone = State.currentListing?.sellerPhone
        if (!phone) {
            await toast(t('common.error'), t('errors.invalidNumber'))
            return
        }
        const resp = await nui('phone-vehicles:callSeller', { number: phone })
        if (resp && resp.ok) {
            // The phone takes over the screen with the call UI; no toast needed.
            return
        }
        const text = (resp && (resp.message || errorMessage(resp.error))) || t('common.error')
        await toast(t('market.contactSeller'), text)
    }

    /* -------------------- sell view -------------------- */

    function populateSelects() {
        const brands = State.bootstrap?.brands || []
        const fuels = State.bootstrap?.fuelTypes || []
        const trans = State.bootstrap?.transmissions || []

        const $b = $('#am-input-brand').empty()
        $b.append(`<option value="">${escapeHtml(t('common.select'))}</option>`)
        brands.forEach((b) => $b.append(`<option value="${escapeHtml(b)}">${escapeHtml(b)}</option>`))

        const $f = $('#am-input-fuel').empty()
        $f.append(`<option value="">${escapeHtml(t('common.select'))}</option>`)
        fuels.forEach((b) => $f.append(`<option value="${escapeHtml(b)}">${escapeHtml(b)}</option>`))

        const $tr = $('#am-input-transmission').empty()
        $tr.append(`<option value="">${escapeHtml(t('common.select'))}</option>`)
        trans.forEach((b) => $tr.append(`<option value="${escapeHtml(b)}">${escapeHtml(b)}</option>`))

        $('#am-photos-hint').text(t('sell.photosHint', { n: State.bootstrap?.listings?.maxPhotosPerListing || 6 }))
    }

    async function renderSell() {
        $('#am-sell-alert').empty()
        // load vehicles
        const list = await nui('phone-vehicles:myVehicles', {}) || []
        State.myVehicles = Array.isArray(list) ? list : []

        const $picker = $('#am-vehicle-picker').empty()
        if (!State.myVehicles.length) {
            $picker.append(`<div class="am-empty">${escapeHtml(t('sell.noVehicles'))}</div>`)
        } else {
            // Clear a draft selection if the chosen vehicle has since been listed.
            if (State.draft.plate) {
                const chosen = State.myVehicles.find((v) => v.plate === State.draft.plate)
                if (chosen && chosen.listed) State.draft.plate = null
            }
            State.myVehicles.forEach((v) => {
                const label = v.modelLabel || v.model || 'Vehicle'
                const listed = !!v.listed
                const classes = [
                    'am-vehicle-card',
                    listed ? 'disabled' : '',
                    (!listed && State.draft.plate === v.plate) ? 'selected' : '',
                ].filter(Boolean).join(' ')
                $picker.append(`
                    <div class="${classes}" data-plate="${escapeHtml(v.plate)}">
                        <div class="vk-left">
                            <span class="model">${escapeHtml(label)}${v.brandLabel ? ' · ' + escapeHtml(v.brandLabel) : ''}</span>
                            <span class="plate">${escapeHtml(v.plate)}</span>
                        </div>
                        ${listed ? `<span class="vk-right no">${escapeHtml(t('sell.alreadyListedBadge'))}</span>` : ''}
                    </div>
                `)
            })
        }
        renderPhotos()
        bindSellInputs()
        const fee = Number(State.bootstrap?.pricing?.listingFee || 0)
        if (fee > 0) {
            $('#am-sell-alert').html(`<div class="am-alert info">${escapeHtml(t('sell.feeNotice', { amount: fmtMoney(fee) }))}</div>`)
        }
    }

    function bindSellInputs() {
        const map = {
            'am-input-title': 'title',
            'am-input-desc': 'desc',
            'am-input-price': 'price',
            'am-input-brand': 'brand',
            'am-input-year': 'year',
            'am-input-color': 'color',
            'am-input-mileage': 'mileage',
            'am-input-location': 'location',
            'am-input-fuel': 'fuel',
            'am-input-transmission': 'transmission',
        }
        Object.keys(map).forEach((id) => {
            const key = map[id]
            const $el = $('#' + id)
            $el.val(State.draft[key] ?? '')
            $el.off('input.am change.am').on('input.am change.am', function () {
                State.draft[key] = $(this).val()
            })
        })
    }

    function renderPhotos() {
        const $grid = $('#am-photos').empty()
        State.draft.photos.forEach((url, i) => {
            $grid.append(`
                <div class="am-photo-thumb">
                    ${photoImg(url)}
                    <button class="remove" data-remove="${i}">
                        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><path d="M18 6L6 18M6 6l12 12"/></svg>
                    </button>
                </div>
            `)
        })
        const max = State.bootstrap?.listings?.maxPhotosPerListing || 6
        if (State.draft.photos.length < max) {
            $grid.append(`
                <div class="am-photo-thumb add" id="am-add-photo">
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14M5 12h14"/></svg>
                </div>
            `)
        }
    }

    async function addPhoto() {
        const a = api()
        let source = 'gallery'
        if (State.bootstrap?.screenshotEnabled && a && typeof a.openOptionPicker === 'function') {
            const ans = await a.openOptionPicker({
                title: t('sell.pickPhotoSource'),
                options: [
                    { key: 'camera', label: t('sell.srcCamera') },
                    { key: 'gallery', label: t('sell.srcGallery') },
                ],
            }).catch(() => null)
            if (!ans || !ans.key) return
            source = ans.key
        }

        let url = null
        if (source === 'camera') {
            const res = await nui('phone-vehicles:capturePhoto', {})
            if (!res || !res.ok) {
                await toast(t('common.error'), t('errors.uploadFailed'))
                return
            }
            url = res.url
        } else if (a && typeof a.pickGalleryMedia === 'function') {
            try {
                const media = await a.pickGalleryMedia({ mediaFilter: 'photos' })
                if (!media) return
                const item = Array.isArray(media) ? media[0] : media
                url = item?.url || item?.thumbnailUrl || item?.uri || item?.src || item?.dataUrl || null
            } catch (e) {
                console.error('[AutoMarket] gallery pick error', e)
                url = null
            }
        }
        if (!url) {
            await toast(t('common.error'), t('errors.uploadFailed'))
            return
        }

        State.draft.photos.push(url)
        renderPhotos()
    }

    async function publish() {
        const d = State.draft
        if (!d.plate) {
            $('#am-sell-alert').html(`<div class="am-alert error">${escapeHtml(t('sell.noVehicles'))}</div>`)
            return
        }
        const price = Number(d.price)
        const min = Number(State.bootstrap?.pricing?.minPrice || 0)
        const max = Number(State.bootstrap?.pricing?.maxPrice || Number.MAX_SAFE_INTEGER)
        if (!Number.isFinite(price) || price <= 0) {
            $('#am-sell-alert').html(`<div class="am-alert error">${escapeHtml(t('sell.invalidPrice'))}</div>`)
            return
        }
        if (price < min) {
            $('#am-sell-alert').html(`<div class="am-alert error">${escapeHtml(t('sell.priceMin', { amount: fmtMoney(min) }))}</div>`)
            return
        }
        if (price > max) {
            $('#am-sell-alert').html(`<div class="am-alert error">${escapeHtml(t('sell.priceMax', { amount: fmtMoney(max) }))}</div>`)
            return
        }

        const veh = State.myVehicles.find((v) => v.plate === d.plate)

        const payload = {
            plate: d.plate,
            model: veh?.modelLabel || veh?.model || null,
            brand: d.brand || veh?.brandLabel || null,
            title: d.title || (veh?.modelLabel || veh?.model || 'Vehicle'),
            description: d.desc || null,
            price,
            mileage: Number(d.mileage) || 0,
            year: Number(d.year) || null,
            color: d.color || null,
            fuel: d.fuel || null,
            transmission: d.transmission || null,
            location: d.location || null,
            photos: d.photos,
            vehicleData: veh?.vehicle || null,
        }

        $('#am-publish').prop('disabled', true).text(t('sell.publishing'))
        const result = await nui('phone-vehicles:publish', payload)
        $('#am-publish').prop('disabled', false).text(t('sell.publish'))

        if (result && result.ok) {
            State.draft = { plate: null, photos: [], title: '', desc: '', price: '', brand: '', year: '', color: '', mileage: '', location: '', fuel: '', transmission: '' }
            await toast(t('common.success'), t('sell.published'))
            setView('mine')
        } else {
            $('#am-sell-alert').html(`<div class="am-alert error">${escapeHtml(errorMessage(result && result.error))}</div>`)
        }
    }

    function errorMessage(code) {
        const map = {
            NOT_OWNER: t('errors.notOwner'),
            INVALID_VEHICLE: t('errors.invalidVehicle'),
            NOT_STORED: t('sell.vehicleNotStored'),
            ALREADY_LISTED: t('errors.alreadyListed'),
            CANNOT_PAY: t('errors.cannotPay'),
            TRANSFER_FAILED: t('errors.transferFailed'),
            LISTING_NOT_FOUND: t('errors.listingNotFound'),
            NOT_LOADED: t('errors.notLoaded'),
            INVALID_PRICE: t('sell.invalidPrice'),
            NOT_ENOUGH_MONEY: t('sell.notEnoughMoney'),
            TOO_MANY_LISTINGS: t('sell.tooManyListings', { max: State.bootstrap?.listings?.maxActivePerPlayer || 5 }),
            CANNOT_BUY_OWN: t('market.cannotBuyOwn'),
            INVALID_NUMBER: t('errors.invalidNumber'),
            CALL_START_FAILED: t('errors.callFailed'),
            EXPORT_ERROR: t('errors.callFailed'),
            NO_RESPONSE: t('errors.sellerUnreachable'),
        }
        return map[code] || t('common.error')
    }

    /* -------------------- mine view -------------------- */

    async function loadMyListings() {
        const $box = $('#am-mine')
        $box.html('<div class="am-skeleton"></div><div class="am-skeleton"></div>')
        const list = await nui('phone-vehicles:myListings', {}) || []
        State.myListings = list
        if (!list.length) {
            $box.html(`<div class="am-empty">${escapeHtml(t('mine.empty'))}</div>`)
            return
        }
        $box.empty()
        list.forEach((l) => {
          try {
            const status = l.status === 'active' ? t('mine.active') : (l.status === 'sold' ? t('mine.sold') : l.status)
            $box.append(`
                <article class="am-card" data-id="${l.id}">
                    <div class="am-card-photo">
                        ${photoImg(l.photos && l.photos[0])}
                        <span class="badge">${escapeHtml(status)}</span>
                        <span class="price">${escapeHtml(fmtMoney(l.price))}</span>
                    </div>
                    <div class="am-card-body">
                        <h4 class="am-card-title">${escapeHtml(l.title || l.model || 'Vehicle')}</h4>
                        <p class="am-card-sub">${escapeHtml(l.plate)} · ${escapeHtml(fmtDate(l.createdAt))}</p>
                        <div class="am-card-meta">
                            <span>👁 ${escapeHtml(l.views || 0)}</span>
                        </div>
                        ${l.status === 'active' ? `
                            <div class="am-actions" style="margin-top:10px;">
                                <button class="am-btn-icon" data-mine-edit="${l.id}" title="${escapeHtml(t('mine.edit'))}">
                                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20h9"/><path d="M16.5 3.5a2.121 2.121 0 1 1 3 3L7 19l-4 1 1-4 12.5-12.5z"/></svg>
                                </button>
                                <button class="am-btn am-btn-danger" data-mine-unlist="${l.id}">${escapeHtml(t('mine.unlist'))}</button>
                            </div>` : ''}
                    </div>
                </article>
            `)
          } catch (err) {
            console.error('[AutoMarket] failed to render my listing', l && l.id, err)
          }
        })
    }

    async function editPrice(id) {
        const a = api()
        if (!a || typeof a.openTextPrompt !== 'function') return
        const listing = State.myListings.find((x) => x.id === id)
        if (!listing) return
        const result = await a.openTextPrompt({
            title: t('mine.edit'),
            placeholder: t('sell.pricePlaceholder'),
            defaultValue: String(listing.price),
        }).catch(() => null)
        const rawPrice = typeof result === 'string' ? result : (result && result.value)
        if (!rawPrice) return
        const price = Number(String(rawPrice).replace(/[^0-9.]/g, ''))
        if (!Number.isFinite(price) || price <= 0) {
            await toast(t('common.error'), t('sell.invalidPrice'))
            return
        }
        const resp = await nui('phone-vehicles:updatePrice', { id, price })
        if (resp && resp.ok) {
            await toast(t('common.success'), '')
            loadMyListings()
        } else {
            await toast(t('common.error'), errorMessage(resp && resp.error))
        }
    }

    async function unlist(id) {
        const a = api()
        if (a && typeof a.openOptionPicker === 'function') {
            const ans = await a.openOptionPicker({
                title: t('mine.confirmUnlist'),
                options: [
                    { key: 'yes', label: t('common.yes') },
                    { key: 'no', label: t('common.no') },
                ],
            }).catch(() => null)
            if (!ans || ans.key !== 'yes') return
        } else if (!confirm(t('mine.confirmUnlist'))) return

        const resp = await nui('phone-vehicles:unlist', { id })
        if (resp && resp.ok) {
            await toast(t('common.success'), t('mine.unlisted'))
            loadMyListings()
        } else {
            await toast(t('common.error'), errorMessage(resp && resp.error))
        }
    }

    /* -------------------- profile -------------------- */

    function renderProfile() {
        const me = State.bootstrap?.me
        if (!me) return
        $('#am-profile-greeting').text(me.name ? me.name : '')

        // avatar + name + phone
        const $inner = $('#am-profile-avatar-inner')
        $inner.find('img').remove()
        if (me.avatar) {
            $inner.prepend(photoImg(me.avatar))
            $('#am-profile-initials').hide()
        } else {
            $('#am-profile-initials').text(initials(me.name)).show()
        }
        $('#am-profile-name').text(me.name || t('common.anonymous'))
        $('#am-profile-phone').text(me.phone || '—')

        // stats
        $('#am-stat-balance').text(fmtMoney(me.balance))
        const active = State.myListings.filter((x) => x.status === 'active').length
        const sold = State.myListings.filter((x) => x.status === 'sold')
        $('#am-stat-listings').text(active)
        $('#am-stat-sales').text(sold.length)
        $('#am-stat-revenue').text(fmtMoney(sold.reduce((s, l) => s + (Number(l.price) || 0), 0)))
    }

    async function editDisplayName() {
        const a = api()
        if (!a || typeof a.openTextPrompt !== 'function') return
        const result = await a.openTextPrompt({
            title: t('profile.editName'),
            placeholder: t('profile.namePlaceholder'),
            defaultValue: State.bootstrap?.me?.name || '',
        }).catch(() => null)
        if (result === null || result === undefined) return
        const raw = typeof result === 'string' ? result : (result.value || '')
        const value = String(raw).trim()
        const resp = await nui('phone-vehicles:updateProfile', { displayName: value })
        if (resp && resp.ok) {
            if (State.bootstrap?.me) {
                State.bootstrap.me.name = resp.name
            }
            renderProfile()
            await toast(t('common.success'), t('profile.nameUpdated'))
        } else {
            await toast(t('common.error'), errorMessage(resp && resp.error))
        }
    }

    async function changeAvatar() {
        const me = State.bootstrap?.me
        if (!me) return
        const a = api()
        let action = 'gallery'
        const hasAvatar = !!me.avatar
        if (a && typeof a.openOptionPicker === 'function') {
            const options = []
            if (State.bootstrap?.screenshotEnabled) options.push({ key: 'camera', label: t('sell.srcCamera') })
            options.push({ key: 'gallery', label: t('sell.srcGallery') })
            if (hasAvatar) options.push({ key: 'remove', label: t('profile.removeAvatar') })
            const ans = await a.openOptionPicker({ title: t('profile.changeAvatar'), options }).catch(() => null)
            if (!ans || !ans.key) return
            action = ans.key
        }

        let url = null
        if (action === 'remove') {
            url = ''
        } else if (action === 'camera') {
            const res = await nui('phone-vehicles:capturePhoto', {})
            if (!res || !res.ok) { await toast(t('common.error'), t('errors.uploadFailed')); return }
            url = res.url
        } else if (a && typeof a.pickGalleryMedia === 'function') {
            try {
                const media = await a.pickGalleryMedia({ mediaFilter: 'photos' })
                if (!media) return
                const item = Array.isArray(media) ? media[0] : media
                url = item?.url || item?.thumbnailUrl || item?.uri || item?.src || item?.dataUrl || null
            } catch (e) { console.error('[AutoMarket] avatar pick error', e); url = null }
        }
        if (url === null) { await toast(t('common.error'), t('errors.uploadFailed')); return }

        const resp = await nui('phone-vehicles:updateProfile', { avatarUrl: url })
        if (resp && resp.ok) {
            if (State.bootstrap?.me) {
                State.bootstrap.me.avatar = resp.avatar || null
                if (resp.name) State.bootstrap.me.name = resp.name
            }
            renderProfile()
            await toast(t('common.success'), t('profile.avatarUpdated'))
        } else {
            await toast(t('common.error'), errorMessage(resp && resp.error))
        }
    }

    /* -------------------- event delegation -------------------- */

    $(function () {
        $(document).on('click', '.am-nav-btn', function () { setView($(this).data('nav')) })
        $(document).on('click', '[data-back]', function () { setView($(this).data('back')) })

        $(document).on('click', '#am-refresh', async function () {
            const view = State.view
            if (view === 'market') renderListings()
            else if (view === 'mine') loadMyListings()
            else if (view === 'sell') renderSell()
            else if (view === 'profile') {
                State.bootstrap = (await nui('phone-vehicles:bootstrap', {})) || State.bootstrap
                renderProfile()
            }
        })

        $(document).on('input', '#am-search-input', function () {
            State.filters.q = $(this).val() || ''
            clearTimeout(window.__amSearchTimer)
            window.__amSearchTimer = setTimeout(renderListings, 220)
        })

        $(document).on('click', '#am-sort-chips .am-chip', function () {
            State.filters.sort = $(this).data('sort')
            populateChips()
            renderListings()
        })
        $(document).on('click', '#am-brand-chips .am-chip', function () {
            State.filters.brand = $(this).data('brand')
            populateChips()
            renderListings()
        })

        $(document).on('click', '.am-card[data-action="open"]', function () {
            const id = Number($(this).data('id'))
            openDetail(id)
        })

        $(document).on('click', '#am-buy', buyCurrent)
        $(document).on('click', '#am-call-seller', callSeller)
        $(document).on('click', '#am-strip .thumb', function () {
            const i = Number($(this).data('i'))
            const photos = State.currentListing?.photos || []
            State.gallery = i
            $('#am-strip .thumb').removeClass('active')
            $(this).addClass('active')
            $('#am-gallery').html(photoImg(photos[i]))
        })

        $(document).on('click', '.am-vehicle-card', function () {
            State.draft.plate = $(this).data('plate')
            $('.am-vehicle-card').removeClass('selected')
            $(this).addClass('selected')
        })
        $(document).on('click', '#am-add-photo', addPhoto)
        $(document).on('click', '.am-photo-thumb .remove', function (e) {
            e.stopPropagation()
            const i = Number($(this).data('remove'))
            State.draft.photos.splice(i, 1)
            renderPhotos()
        })
        $(document).on('click', '#am-publish', publish)

        $(document).on('click', '[data-mine-edit]', function () { editPrice(Number($(this).data('mine-edit'))) })
        $(document).on('click', '[data-mine-unlist]', function () { unlist(Number($(this).data('mine-unlist'))) })

        $(document).on('click', '#am-profile-avatar', changeAvatar)
        $(document).on('click', '#am-profile-name-edit', editDisplayName)
    })

    /* -------------------- public hooks -------------------- */

    window.AutoMarket = {
        start: async function (opts) {
            if (opts && opts.offline) {
                applyI18nIn(document)
                $('#am-listings').html(`<div class="am-empty">${t('common.error')}</div>`)
                return
            }
            await bootstrap()
        },
        onBridgeReady: async function () { /* theme already applied in main.js */ },
        onAppOpened: async function () {
            // refresh data when reopened
            if (State.view === 'market') renderListings()
            else if (State.view === 'mine') loadMyListings()
        },
    }
})()
