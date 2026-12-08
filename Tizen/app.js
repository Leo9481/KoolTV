(function () {
    "use strict";

    const KOOL_CATALOGUE = "https://kool.to/live/catalog/live/channels.json";
    const KOOL_RESOLVE = "https://kool.to/live/resolve";
    const MAX_PAGES = 500;
    const RENDER_CHUNK = 40;
    function getGridCols() {
        return (window.innerWidth / Math.max(window.innerHeight, 1)) >= 2.0 ? 5 : 4;
    }

    const STORAGE_KEYS = {
        library: "KoolTV.library.v1",
        favourites: "KoolTV.favourites.v1",
        country: "KoolTV.selectedCountry.v1",
        source: "KoolTV.source.v1",
        lastRefresh: "KoolTV.lastCatalogueRefresh.v1",
        epgUrl: "KoolTV.epgURL.v1",
        epgDisabled: "KoolTV.epgDisabled.v1",
    };

    const PALETTE = [
        { bg: "#db3d57", glow: "rgba(219, 61, 87, 0.50)" },
        { bg: "#3884eb", glow: "rgba(56, 132, 235, 0.50)" },
        { bg: "#29a885", glow: "rgba(41, 168, 133, 0.50)" },
        { bg: "#e0852e", glow: "rgba(224, 133, 46, 0.50)" },
        { bg: "#8c57e0", glow: "rgba(140, 87, 224, 0.50)" },
        { bg: "#269ec2", glow: "rgba(38, 158, 194, 0.50)" },
        { bg: "#c74794", glow: "rgba(199, 71, 148, 0.50)" },
        { bg: "#5c70e0", glow: "rgba(92, 112, 224, 0.50)" },
        { bg: "#70a842", glow: "rgba(112, 168, 66, 0.50)" },
        { bg: "#bd7542", glow: "rgba(189, 117, 66, 0.50)" },
    ];

    const state = {
        channels: [],
        channelsById: new Map(),
        favorites: [],
        favoriteSet: new Set(),
        countries: [],
        source: localStorage.getItem(STORAGE_KEYS.source) || KOOL_CATALOGUE,
        country: localStorage.getItem(STORAGE_KEYS.country) || "",
        query: "",
        tab: "favorites", // "favorites" | "all"
        visible: [],
        renderedCount: 0,

        // EPG
        epgByName: null,
        epgLastLoadedAt: 0,

        // Focus management
        zone: "sidebar", // "sidebar" | "filter" | "grid" | "country-modal" | "settings-modal" | "player" | "player-error"
        sidebarIdx: 0,
        filterIdx: 0,
        gridIdx: 0,
        modalIdx: 0,
        errorIdx: 1,

        // Playback
        playerQueue: [],
        playerIdx: 0,
        playerPaused: false,
        playToken: 0,
        hadStartedPlaying: false,
        autoRetried: false,
        osdTimer: null,
        toastTimer: null,

        // Hold-Enter favourite toggle
        enterDownAt: 0,
        enterHoldTimer: null,
        suppressEnterUp: false,
    };

    const els = {
        navFavourites: document.getElementById("nav-favourites"),
        navAll: document.getElementById("nav-all"),
        navSettings: document.getElementById("nav-settings"),
        countFavourites: document.getElementById("count-favourites"),
        countAll: document.getElementById("count-all"),
        heroBadge: document.getElementById("hero-badge"),
        heroTitle: document.getElementById("hero-title"),
        heroStar: document.getElementById("hero-star"),
        heroEpg: document.getElementById("hero-epg"),
        heroEpgTitle: document.getElementById("hero-epg-title"),
        heroEpgTime: document.getElementById("hero-epg-time"),
        heroEpgFill: document.getElementById("hero-epg-fill"),
        heroEpgNext: document.getElementById("hero-epg-next"),
        heroCountry: document.getElementById("hero-country"),
        heroHint: document.getElementById("hero-hint"),
        statusPill: document.getElementById("status-pill"),
        filterBar: document.getElementById("filter-bar"),
        searchInput: document.getElementById("search-input"),
        countryBtn: document.getElementById("country-btn"),
        countryLabel: document.getElementById("country-label"),
        skyBtn: document.getElementById("sky-btn"),
        visibleCount: document.getElementById("visible-count"),
        gridWrap: document.getElementById("grid-wrap"),
        channelGrid: document.getElementById("channel-grid"),
        emptyState: document.getElementById("empty-state"),
        emptyTitle: document.getElementById("empty-title"),
        emptySub: document.getElementById("empty-sub"),
        countryModal: document.getElementById("country-modal"),
        countryList: document.getElementById("country-list"),
        countryClose: document.getElementById("country-close"),
        settingsModal: document.getElementById("settings-modal"),
        settingsDone: document.getElementById("settings-done"),
        btnLoadKool: document.getElementById("btn-load-kool"),
        customSourceInput: document.getElementById("custom-source-input"),
        btnLoadCustom: document.getElementById("btn-load-custom"),
        btnLoadEpgItaly: document.getElementById("btn-load-epg-italy"),
        epgUrlInput: document.getElementById("epg-url-input"),
        btnLoadEpgCustom: document.getElementById("btn-load-epg-custom"),
        btnClearEpg: document.getElementById("btn-clear-epg"),
        backupUrlInput: document.getElementById("backup-url-input"),
        btnExport: document.getElementById("btn-export"),
        btnRestoreMerge: document.getElementById("btn-restore-merge"),
        btnRestoreReplace: document.getElementById("btn-restore-replace"),
        settingsStatus: document.getElementById("settings-status"),
        playerOverlay: document.getElementById("player-overlay"),
        playerLoading: document.getElementById("player-loading"),
        playerLoadingText: document.getElementById("player-loading-text"),
        playerError: document.getElementById("player-error"),
        playerErrorTitle: document.getElementById("player-error-title"),
        playerErrorDetail: document.getElementById("player-error-detail"),
        errPrev: document.getElementById("err-prev"),
        errRetry: document.getElementById("err-retry"),
        errNext: document.getElementById("err-next"),
        errBack: document.getElementById("err-back"),
        playerOsd: document.getElementById("player-osd"),
        osdBadge: document.getElementById("osd-badge"),
        osdName: document.getElementById("osd-name"),
        osdStar: document.getElementById("osd-star"),
        osdEpg: document.getElementById("osd-epg"),
        osdEpgTitle: document.getElementById("osd-epg-title"),
        osdEpgTime: document.getElementById("osd-epg-time"),
        osdEpgFill: document.getElementById("osd-epg-fill"),
        osdIndex: document.getElementById("osd-index"),
        osdCountry: document.getElementById("osd-country"),
        toast: document.getElementById("toast"),
        htmlVideo: document.getElementById("html-video"),
    };

    const hasAVPlay = typeof window.webapis !== "undefined" && window.webapis && window.webapis.avplay;

    // --- Helpers ---
    function accentFor(channel) {
        let hash = 5381;
        const s = (channel.name || "").toLowerCase();
        for (let i = 0; i < s.length; i++) {
            hash = ((hash << 5) + hash + s.charCodeAt(i)) >>> 0;
        }
        return PALETTE[hash % PALETTE.length];
    }

    function monogramFor(name) {
        const cleaned = (name || "").replace(/\s*\([^)]*\)\s*/g, " ").trim();
        const words = cleaned.split(/[^A-Za-z0-9]+/).filter(Boolean);
        if (!words.length) return (name || "TV").slice(0, 2).toUpperCase();
        if (/^\d+$/.test(words[0])) return words[0].slice(0, 2);
        if (words.length >= 2) return (words[0][0] + words[1][0]).toUpperCase();
        return words[0].slice(0, 2).toUpperCase();
    }

    function showToast(msg) {
        clearTimeout(state.toastTimer);
        els.toast.textContent = msg;
        els.toast.classList.remove("hidden");
        state.toastTimer = setTimeout(() => els.toast.classList.add("hidden"), 2000);
    }

    function setStatusPill(text) {
        if (text) {
            els.statusPill.textContent = text;
            els.statusPill.classList.remove("hidden");
        } else {
            els.statusPill.classList.add("hidden");
        }
    }

    function setSettingsStatus(text) {
        if (text) {
            els.settingsStatus.textContent = text;
            els.settingsStatus.classList.remove("hidden");
        } else {
            els.settingsStatus.classList.add("hidden");
        }
    }

    // --- Persistence ---
    function rebuildIndexes() {
        state.channelsById = new Map();
        const countrySet = new Set();
        for (const ch of state.channels) {
            state.channelsById.set(ch.id, ch);
            if (ch.country) countrySet.add(ch.country);
        }
        state.favoriteSet = new Set(state.favorites);
        state.countries = Array.from(countrySet).sort();
        if (state.country && state.countries.length && !state.countries.includes(state.country)) {
            state.country = "";
            localStorage.removeItem(STORAGE_KEYS.country);
        }
        els.countFavourites.textContent = String(state.favorites.length);
        els.countAll.textContent = String(state.channels.length);
    }

    function saveFavourites() {
        const backup = {
            version: 1,
            favourites: state.favorites
                .map((id) => state.channelsById.get(id))
                .filter(Boolean)
                .map((ch) => ({ id: ch.id, name: ch.name })),
        };
        try {
            localStorage.setItem(STORAGE_KEYS.favourites, JSON.stringify(backup));
        } catch (_) {}
    }

    function saveLibrary() {
        saveFavourites();
        try {
            localStorage.setItem(STORAGE_KEYS.source, state.source);
            localStorage.setItem(STORAGE_KEYS.library, JSON.stringify(state.channels));
            localStorage.setItem(STORAGE_KEYS.lastRefresh, String(Date.now()));
        } catch (_) {
            // If TV localStorage quota is tight, favourites are still persisted safely above.
        }
    }

    function loadStoredState() {
        try {
            const rawFav = localStorage.getItem(STORAGE_KEYS.favourites);
            if (rawFav) {
                const parsed = JSON.parse(rawFav);
                if (parsed && Array.isArray(parsed.favourites)) {
                    state.favorites = parsed.favourites.map((f) => f.id).filter(Boolean);
                }
            }
        } catch (_) {}

        try {
            const rawLib = localStorage.getItem(STORAGE_KEYS.library);
            if (rawLib) {
                const parsed = JSON.parse(rawLib);
                if (Array.isArray(parsed)) {
                    state.channels = parsed;
                }
            }
        } catch (_) {}

        rebuildIndexes();
        if (state.favorites.length === 0 && state.channels.length > 0) {
            state.tab = "all";
            state.sidebarIdx = 1;
        }
    }

    // --- Kool.to & Custom Provider ---
    async function loadKoolCatalogue() {
        setStatusPill("Loading Kool.to live channels…");
        setSettingsStatus("Loading Kool.to live channels…");
        let url = KOOL_CATALOGUE;
        const seenCursors = new Set();
        const seenIds = new Set();
        const loaded = [];

        try {
            while (true) {
                const res = await fetch(url, { cache: "no-store" });
                if (!res.ok) throw new Error("HTTP " + res.status);
                const page = await res.json();
                const items = Array.isArray(page.items) ? page.items : [];

                for (const item of items) {
                    if (!item || item.type !== "live") continue;
                    const id = typeof item.id === "string" ? item.id.trim() : "";
                    const name = typeof item.name === "string" ? item.name.trim() : "";
                    const rawUrl = typeof item.url === "string" ? item.url.trim() : "";
                    if (!id || !name || !rawUrl.startsWith("https://kool.to/live/play/")) continue;
                    if (seenIds.has(id)) continue;
                    seenIds.add(id);

                    const country = Array.isArray(item.tags) && item.tags.length ? String(item.tags[0]) : null;
                    const resolver = KOOL_RESOLVE + "?url=" + encodeURIComponent(rawUrl);
                    loaded.push({ id: "kool-live:" + id, name, country, resolver });
                }

                const cursor = typeof page.nextCursor === "string" ? page.nextCursor : "";
                if (!cursor) break;
                if (seenCursors.size >= MAX_PAGES || seenCursors.has(cursor) || items.length === 0) break;
                seenCursors.add(cursor);
                url = KOOL_CATALOGUE + "?cursor=" + encodeURIComponent(cursor);
            }

            if (!loaded.length) throw new Error("Catalogue is empty.");
            state.channels = loaded;
            state.source = KOOL_CATALOGUE;
            rebuildIndexes();
            saveLibrary();
            setStatusPill("");
            setSettingsStatus("Loaded " + loaded.length + " channels.");
            if (state.favorites.length === 0) {
                state.tab = "all";
                state.sidebarIdx = 1;
            }
            refreshView();
        } catch (err) {
            setStatusPill("Could not load Kool.to. Retry in Settings.");
            setSettingsStatus("Load failed: " + (err && err.message ? err.message : "Network error"));
        }
    }

    async function loadCustomCatalogue(address) {
        const trimmed = (address || "").trim();
        if (!trimmed.startsWith("https://")) {
            setSettingsStatus("Enter a valid HTTPS catalogue URL.");
            return;
        }
        if (trimmed === KOOL_CATALOGUE) {
            return loadKoolCatalogue();
        }
        setSettingsStatus("Loading custom catalogue…");
        try {
            const res = await fetch(trimmed, { cache: "no-store" });
            if (!res.ok) throw new Error("HTTP " + res.status);
            const feed = await res.json();
            if (!feed || feed.version !== 1 || !Array.isArray(feed.channels) || !feed.channels.length) {
                throw new Error("Invalid feed format.");
            }
            const loaded = [];
            const seen = new Set();
            for (const entry of feed.channels) {
                if (!entry || !entry.id || !entry.name || seen.has(entry.id)) continue;
                seen.add(entry.id);
                loaded.push({
                    id: feed.provider + ":" + entry.id,
                    name: String(entry.name).trim(),
                    country: entry.country || null,
                    url: entry.stream || null,
                    resolver: entry.resolver || null,
                });
            }
            if (!loaded.length) throw new Error("Catalogue is empty.");
            state.channels = loaded;
            state.source = trimmed;
            rebuildIndexes();
            saveLibrary();
            setSettingsStatus("Loaded " + loaded.length + " channels.");
            refreshView();
        } catch (err) {
            setSettingsStatus("Load failed: " + (err && err.message ? err.message : "Network error"));
        }
    }

    async function resolveStreamUrl(channel) {
        if (channel.resolver) {
            const res = await fetch(channel.resolver, { cache: "no-store" });
            if (!res.ok) throw new Error("Resolver HTTP " + res.status);
            const data = await res.json();
            if (!data || !data.url) throw new Error("Resolver returned no stream URL.");
            return data.url;
        }
        if (channel.url) return channel.url;
        throw new Error("Channel has no playable stream.");
    }

    // --- Backup Export / Restore ---
    async function exportBackup() {
        const url = els.backupUrlInput.value.trim();
        if (!url.startsWith("https://")) {
            setSettingsStatus("Enter a valid HTTPS backup URL.");
            return;
        }
        setSettingsStatus("Uploading backup…");
        const payload = {
            version: 1,
            favourites: state.favorites
                .map((id) => state.channelsById.get(id))
                .filter(Boolean)
                .map((ch) => ({ id: ch.id, name: ch.name })),
        };
        try {
            const res = await fetch(url, {
                method: "PUT",
                headers: { "Content-Type": "application/json", "If-None-Match": "*" },
                body: JSON.stringify(payload),
            });
            if (!res.ok) throw new Error("HTTP " + res.status);
            setSettingsStatus("Backup uploaded (" + payload.favourites.length + " favourites).");
        } catch (err) {
            setSettingsStatus("Export failed: " + (err && err.message ? err.message : "Network error"));
        }
    }

    async function restoreBackup(replace) {
        const url = els.backupUrlInput.value.trim();
        if (!url.startsWith("https://")) {
            setSettingsStatus("Enter a valid HTTPS backup URL.");
            return;
        }
        setSettingsStatus("Downloading backup…");
        try {
            const res = await fetch(url, { cache: "no-store" });
            if (!res.ok) throw new Error("HTTP " + res.status);
            const backup = await res.json();
            if (!backup || backup.version !== 1 || !Array.isArray(backup.favourites)) {
                throw new Error("Invalid backup file.");
            }
            const incomingIds = backup.favourites.map((f) => f.id).filter(Boolean);
            if (replace) {
                state.favorites = Array.from(new Set(incomingIds));
            } else {
                const merged = new Set(state.favorites);
                for (const id of incomingIds) merged.add(id);
                state.favorites = Array.from(merged);
            }
            rebuildIndexes();
            saveFavourites();
            setSettingsStatus("Restored " + state.favorites.length + " favourites.");
            refreshView();
        } catch (err) {
            setSettingsStatus("Restore failed: " + (err && err.message ? err.message : "Network error"));
        }
    }

    // --- Filtering & Rendering ---
    function computeVisible() {
        const base = state.tab === "favorites"
            ? state.favorites.map((id) => state.channelsById.get(id)).filter(Boolean)
            : state.channels;
        const q = state.query.trim().toLowerCase();
        const activeCountry = state.tab === "all" && state.country && state.countries.includes(state.country)
            ? state.country
            : "";

        state.visible = base.filter((ch) => {
            if (activeCountry && ch.country !== activeCountry) return false;
            if (q && !ch.name.toLowerCase().includes(q)) return false;
            return true;
        });
    }

    // --- EPG & Periodic Auto-Refresh ---
    function getSavedEpgUrl() {
        if (localStorage.getItem(STORAGE_KEYS.epgDisabled) === "1") return "";
        return localStorage.getItem(STORAGE_KEYS.epgUrl) || (window.KoolEPG ? window.KoolEPG.DEFAULT_ITALY_EPG : "");
    }

    async function loadEPG(address, saveUrl) {
        if (!window.KoolEPG) return;
        const trimmed = String(address || "").trim();
        if (!trimmed.startsWith("https://")) {
            setSettingsStatus("Enter a valid HTTPS XMLTV URL.");
            return;
        }
        setStatusPill("Loading TV Guide…");
        setSettingsStatus("Loading TV Guide…");
        try {
            const res = await fetch(trimmed, { cache: "no-store" });
            if (!res.ok) throw new Error("HTTP " + res.status);
            const buf = await res.arrayBuffer();
            const xmlText = await window.KoolEPG.decompressToText(buf);
            const parsed = window.KoolEPG.parseXMLTV(xmlText);
            state.epgByName = parsed.byName;
            state.epgLastLoadedAt = Date.now();
            if (saveUrl) {
                localStorage.removeItem(STORAGE_KEYS.epgDisabled);
                localStorage.setItem(STORAGE_KEYS.epgUrl, trimmed);
            }
            setStatusPill("");
            setSettingsStatus("Loaded TV Guide for " + parsed.count + " channels.");
            refreshView();
            if (state.zone === "player") flashOSD();
        } catch (err) {
            setStatusPill("");
            setSettingsStatus("TV Guide load failed: " + (err && err.message ? err.message : "Network error"));
        }
    }

    function clearEPG() {
        localStorage.removeItem(STORAGE_KEYS.epgUrl);
        localStorage.setItem(STORAGE_KEYS.epgDisabled, "1");
        state.epgByName = null;
        state.epgLastLoadedAt = 0;
        els.epgUrlInput.value = "";
        setSettingsStatus("Cleared TV Guide.");
        refreshView();
    }

    async function refreshEPGIfConfigured(force) {
        if (!window.KoolEPG) return;
        if (localStorage.getItem(STORAGE_KEYS.epgDisabled) === "1") return;
        const url = getSavedEpgUrl();
        if (!url) return;
        if (!force && state.epgLastLoadedAt && (Date.now() - state.epgLastLoadedAt) < 4 * 3600000) return;
        await loadEPG(url, false);
    }

    async function refreshCatalogueIfStale() {
        if (!state.source) return;
        const last = parseInt(localStorage.getItem(STORAGE_KEYS.lastRefresh) || "0", 10);
        if (last > 0 && (Date.now() - last) < 6 * 3600000) return;
        if (state.source === KOOL_CATALOGUE) {
            await loadKoolCatalogue();
        } else {
            await loadCustomCatalogue(state.source);
        }
    }

    function createPosterNode(channel, idx) {
        const accent = accentFor(channel);
        const card = document.createElement("div");
        card.className = "poster-card";
        card.dataset.idx = String(idx);
        card.style.borderTop = `5px solid ${accent.bg}`;

        const wm = document.createElement("div");
        wm.className = "poster-watermark";
        wm.textContent = monogramFor(channel.name);
        card.appendChild(wm);

        const top = document.createElement("div");
        top.className = "poster-top";
        const cBadge = document.createElement("span");
        if (channel.country) {
            cBadge.className = "poster-country";
            cBadge.textContent = channel.country;
        }
        top.appendChild(cBadge);

        if (state.favoriteSet.has(channel.id)) {
            const star = document.createElement("span");
            star.className = "poster-star";
            star.textContent = "★";
            top.appendChild(star);
        }
        card.appendChild(top);

        const name = document.createElement("div");
        name.className = "poster-name";
        name.textContent = channel.name;
        card.appendChild(name);

        const nn = state.epgByName && window.KoolEPG ? window.KoolEPG.nowNext(state.epgByName, channel.name) : null;
        if (nn) {
            const epgWrap = document.createElement("div");
            epgWrap.className = "poster-epg";
            const epgTitle = document.createElement("div");
            epgTitle.className = "poster-epg-title";
            epgTitle.textContent = nn.now.title;
            const bar = document.createElement("div");
            bar.className = "epg-bar";
            const fill = document.createElement("div");
            fill.className = "epg-fill";
            fill.style.width = Math.max(4, Math.round(nn.now.progress * 100)) + "%";
            bar.appendChild(fill);
            epgWrap.appendChild(epgTitle);
            epgWrap.appendChild(bar);
            card.appendChild(epgWrap);
        }

        card.addEventListener("click", () => {
            state.zone = "grid";
            state.gridIdx = idx;
            openPlayer(state.visible, idx);
        });

        return card;
    }

    function appendNextChunk() {
        const end = Math.min(state.renderedCount + RENDER_CHUNK, state.visible.length);
        if (end <= state.renderedCount) return;
        const frag = document.createDocumentFragment();
        for (let i = state.renderedCount; i < end; i++) {
            frag.appendChild(createPosterNode(state.visible[i], i));
        }
        els.channelGrid.appendChild(frag);
        state.renderedCount = end;
    }

    function ensureRendered(index) {
        const cols = getGridCols();
        while (state.renderedCount <= index + cols * 3 && state.renderedCount < state.visible.length) {
            appendNextChunk();
        }
    }

    function updateHero() {
        const ch = (state.zone === "grid" && state.visible[state.gridIdx]) || state.visible[0] || null;
        if (!ch) {
            els.heroBadge.textContent = "TV";
            els.heroBadge.style.background = "linear-gradient(135deg, #e6384f, #9e1f34)";
            els.heroTitle.textContent = "KoolTV Live";
            els.heroStar.classList.add("hidden");
            els.heroCountry.classList.add("hidden");
            els.heroEpg.classList.add("hidden");
            return;
        }
        const accent = accentFor(ch);
        els.heroBadge.textContent = monogramFor(ch.name);
        els.heroBadge.style.background = `linear-gradient(135deg, ${accent.bg}, #1a1d28)`;
        els.heroTitle.textContent = ch.name;
        els.heroStar.classList.toggle("hidden", !state.favoriteSet.has(ch.id));
        if (ch.country) {
            els.heroCountry.textContent = ch.country;
            els.heroCountry.classList.remove("hidden");
        } else {
            els.heroCountry.classList.add("hidden");
        }

        const nn = state.epgByName && window.KoolEPG ? window.KoolEPG.nowNext(state.epgByName, ch.name) : null;
        if (nn) {
            els.heroEpgTitle.textContent = nn.now.title;
            els.heroEpgTime.textContent = nn.now.timeRange;
            els.heroEpgFill.style.width = Math.max(4, Math.round(nn.now.progress * 100)) + "%";
            if (nn.next) {
                els.heroEpgNext.textContent = "Next: " + nn.next.title + " (" + nn.next.timeRange + ")";
                els.heroEpgNext.classList.remove("hidden");
            } else {
                els.heroEpgNext.classList.add("hidden");
            }
            els.heroEpg.classList.remove("hidden");
        } else {
            els.heroEpg.classList.add("hidden");
        }
    }

    function refreshView() {
        computeVisible();

        els.navFavourites.classList.toggle("active", state.tab === "favorites");
        els.navAll.classList.toggle("active", state.tab === "all");

        const isSky = state.query.trim().toLowerCase() === "sky";
        els.skyBtn.classList.toggle("active", isSky);
        els.skyBtn.textContent = isSky ? "✕ Sky" : "🔍 Sky";
        els.countryLabel.textContent = state.country || "Country";
        els.countryBtn.classList.toggle("hidden", state.tab === "favorites" || state.countries.length === 0);
        els.skyBtn.classList.toggle("hidden", state.tab === "favorites");

        els.visibleCount.textContent = `${state.visible.length} ${state.visible.length === 1 ? "channel" : "channels"}`;

        els.channelGrid.innerHTML = "";
        state.renderedCount = 0;

        if (state.visible.length === 0) {
            els.emptyState.classList.remove("hidden");
            els.emptyTitle.textContent = state.tab === "favorites" ? "No favourites yet" : "No matching channels";
            els.emptySub.textContent = state.tab === "favorites"
                ? "Open All channels and hold Select (or press Red) on any poster to add a favourite."
                : "Adjust your search or country filter, or load Kool.to Live TV in Settings.";
            if (state.zone === "grid") {
                state.zone = "sidebar";
            }
        } else {
            els.emptyState.classList.add("hidden");
            if (state.gridIdx >= state.visible.length) {
                state.gridIdx = Math.max(0, state.visible.length - 1);
            }
            ensureRendered(state.gridIdx);
        }

        applyFocus();
    }

    function toggleFavorite(channel) {
        if (!channel) return;
        const exists = state.favoriteSet.has(channel.id);
        if (exists) {
            state.favorites = state.favorites.filter((id) => id !== channel.id);
        } else {
            state.favorites.push(channel.id);
        }
        rebuildIndexes();
        saveFavourites();
        showToast(exists ? `Removed ${channel.name} from Favourites` : `★ Added ${channel.name} to Favourites`);
        refreshView();
    }

    // --- Focus Rendering ---
    let lastFocusedEl = null;

    function setFocusedEl(el) {
        if (lastFocusedEl === el) return;
        if (lastFocusedEl) lastFocusedEl.classList.remove("focused");
        lastFocusedEl = el || null;
        if (lastFocusedEl) lastFocusedEl.classList.add("focused");
    }

    function getVisibleFilterEls() {
        return [els.searchInput, els.countryBtn, els.skyBtn].filter((el) => !el.classList.contains("hidden"));
    }

    function getModalEls(modalName) {
        if (modalName === "country-modal") {
            return [els.countryClose, ...Array.from(els.countryList.querySelectorAll(".country-item"))];
        }
        return Array.from(els.settingsModal.querySelectorAll(".modal-focusable"));
    }

    function getErrorEls() {
        return [els.errPrev, els.errRetry, els.errNext, els.errBack].filter((el) => !el.classList.contains("hidden"));
    }

    function applyFocus() {
        let target = null;

        if (state.zone === "sidebar") {
            const items = [els.navFavourites, els.navAll, els.navSettings];
            state.sidebarIdx = Math.max(0, Math.min(state.sidebarIdx, items.length - 1));
            target = items[state.sidebarIdx];
        } else if (state.zone === "filter") {
            const items = getVisibleFilterEls();
            state.filterIdx = Math.max(0, Math.min(state.filterIdx, items.length - 1));
            target = items[state.filterIdx] || null;
        } else if (state.zone === "grid" && state.visible.length > 0) {
            state.gridIdx = Math.max(0, Math.min(state.gridIdx, state.visible.length - 1));
            ensureRendered(state.gridIdx);
            target = els.channelGrid.children[state.gridIdx] || null;
            if (target) {
                target.scrollIntoView({ block: "nearest" });
            }
        } else if (state.zone === "country-modal" || state.zone === "settings-modal") {
            const items = getModalEls(state.zone);
            state.modalIdx = Math.max(0, Math.min(state.modalIdx, items.length - 1));
            target = items[state.modalIdx] || null;
            if (target) {
                target.scrollIntoView({ block: "nearest" });
            }
        } else if (state.zone === "player-error") {
            const items = getErrorEls();
            state.errorIdx = Math.max(0, Math.min(state.errorIdx, items.length - 1));
            target = items[state.errorIdx] || null;
        }

        setFocusedEl(target);
        updateHero();
    }

    // --- Modals ---
    function openCountryModal() {
        els.countryList.innerHTML = "";
        const allBtn = document.createElement("button");
        allBtn.className = "action-btn country-item" + (state.country === "" ? " prominent" : "");
        allBtn.textContent = "All Countries";
        allBtn.dataset.country = "";
        allBtn.addEventListener("click", () => selectCountry(""));
        els.countryList.appendChild(allBtn);

        for (const c of state.countries) {
            const btn = document.createElement("button");
            btn.className = "action-btn country-item" + (state.country === c ? " prominent" : "");
            btn.textContent = c;
            btn.dataset.country = c;
            btn.addEventListener("click", () => selectCountry(c));
            els.countryList.appendChild(btn);
        }

        els.countryModal.classList.remove("hidden");
        state.zone = "country-modal";
        state.modalIdx = 1;
        applyFocus();
    }

    function selectCountry(value) {
        state.country = value;
        if (value) localStorage.setItem(STORAGE_KEYS.country, value);
        else localStorage.removeItem(STORAGE_KEYS.country);
        closeModals();
        state.gridIdx = 0;
        refreshView();
    }

    function openSettingsModal() {
        els.customSourceInput.value = state.source || KOOL_CATALOGUE;
        els.epgUrlInput.value = getSavedEpgUrl();
        els.settingsModal.classList.remove("hidden");
        state.zone = "settings-modal";
        state.modalIdx = 1; // Load Kool.to Live TV
        applyFocus();
    }

    function closeModals() {
        els.countryModal.classList.add("hidden");
        els.settingsModal.classList.add("hidden");
        els.searchInput.blur();
        els.customSourceInput.blur();
        els.epgUrlInput.blur();
        els.backupUrlInput.blur();
        state.zone = state.visible.length ? "grid" : "sidebar";
        applyFocus();
    }

    // --- Fullscreen Player (Tizen AVPlay + HTML5 Fallback) ---
    function stopPlayback() {
        state.playerPaused = false;
        if (hasAVPlay) {
            try {
                const avState = window.webapis.avplay.getState();
                if (avState !== "NONE") {
                    window.webapis.avplay.stop();
                    window.webapis.avplay.close();
                }
            } catch (_) {}
        }
        els.htmlVideo.pause();
        els.htmlVideo.removeAttribute("src");
        els.htmlVideo.load();
        document.body.classList.remove("html-video-active");
    }

    function flashOSD() {
        const ch = state.playerQueue[state.playerIdx];
        if (!ch) return;
        const accent = accentFor(ch);
        els.osdBadge.textContent = monogramFor(ch.name);
        els.osdBadge.style.background = `linear-gradient(135deg, ${accent.bg}, #1a1d28)`;
        els.osdName.textContent = ch.name;
        els.osdStar.classList.toggle("hidden", !state.favoriteSet.has(ch.id));
        els.osdIndex.textContent = `${state.playerIdx + 1} / ${state.playerQueue.length}`;
        els.osdCountry.textContent = ch.country || "";

        const nn = state.epgByName && window.KoolEPG ? window.KoolEPG.nowNext(state.epgByName, ch.name) : null;
        if (nn) {
            els.osdEpgTitle.textContent = nn.now.title;
            els.osdEpgTime.textContent = nn.now.timeRange;
            els.osdEpgFill.style.width = Math.max(4, Math.round(nn.now.progress * 100)) + "%";
            els.osdEpg.classList.remove("hidden");
        } else {
            els.osdEpg.classList.add("hidden");
        }

        clearTimeout(state.osdTimer);
        els.playerOsd.classList.remove("hidden");
        state.osdTimer = setTimeout(() => els.playerOsd.classList.add("hidden"), 3500);
    }

    function showPlayerError(channel, detail) {
        if (state.hadStartedPlaying && !state.autoRetried && channel && channel.resolver) {
            state.autoRetried = true;
            state.hadStartedPlaying = false;
            tuneCurrentChannel();
            return;
        }
        stopPlayback();
        els.playerLoading.classList.add("hidden");
        els.playerOsd.classList.add("hidden");
        els.playerErrorTitle.textContent = `Unable to play ${channel.name}.`;
        els.playerErrorDetail.textContent = detail || "Stream could not be loaded.";
        const multi = state.playerQueue.length > 1;
        els.errPrev.classList.toggle("hidden", !multi);
        els.errNext.classList.toggle("hidden", !multi);
        els.playerError.classList.remove("hidden");
        state.zone = "player-error";
        state.errorIdx = multi ? 1 : 0; // Retry
        applyFocus();
    }

    async function tuneCurrentChannel() {
        const channel = state.playerQueue[state.playerIdx];
        if (!channel) return;
        const token = ++state.playToken;
        state.hadStartedPlaying = false;

        stopPlayback();
        els.playerError.classList.add("hidden");
        els.playerLoadingText.textContent = `Tuning ${channel.name}…`;
        els.playerLoading.classList.remove("hidden");
        state.zone = "player";
        flashOSD();

        try {
            const streamUrl = await resolveStreamUrl(channel);
            if (token !== state.playToken) return;

            if (hasAVPlay) {
                const avplay = window.webapis.avplay;
                avplay.open(streamUrl);
                avplay.setDisplayRect(0, 0, window.innerWidth || 1920, window.innerHeight || 1080);
                try {
                    avplay.setDisplayMethod(
                        state.aspectFill ? "PLAYER_DISPLAY_MODE_FULL_SCREEN" : "PLAYER_DISPLAY_MODE_LETTER_BOX"
                    );
                } catch (_) {}
                avplay.setListener({
                    onbufferingstart: () => {
                        if (token === state.playToken) els.playerLoading.classList.remove("hidden");
                    },
                    onbufferingcomplete: () => {
                        if (token === state.playToken) els.playerLoading.classList.add("hidden");
                    },
                    onerror: (errType) => {
                        if (token === state.playToken) showPlayerError(channel, "AVPlay error: " + errType);
                    },
                    onstreamcompleted: () => {
                        if (token === state.playToken) showPlayerError(channel, "Stream ended.");
                    },
                });
                avplay.prepareAsync(
                    () => {
                        if (token !== state.playToken) return;
                        els.playerLoading.classList.add("hidden");
                        state.hadStartedPlaying = true;
                        avplay.play();
                    },
                    (err) => {
                        if (token !== state.playToken) return;
                        showPlayerError(channel, String(err || "Prepare failed"));
                    }
                );
            } else {
                // Desktop browser preview fallback
                document.body.classList.add("html-video-active");
                els.htmlVideo.src = streamUrl;
                els.htmlVideo.onplaying = () => {
                    if (token === state.playToken) {
                        state.hadStartedPlaying = true;
                        els.playerLoading.classList.add("hidden");
                    }
                };
                els.htmlVideo.onerror = () => {
                    if (token === state.playToken) showPlayerError(channel, "Browser could not play HLS stream directly.");
                };
                await els.htmlVideo.play();
            }
        } catch (err) {
            if (token !== state.playToken) return;
            showPlayerError(channel, err && err.message ? err.message : "Network error");
        }
    }

    function openPlayer(queue, index) {
        if (!queue.length) return;
        state.playerQueue = queue.slice();
        state.playerIdx = Math.max(0, Math.min(index, queue.length - 1));
        state.autoRetried = false;
        document.documentElement.classList.add("fullscreen-playing");
        document.body.classList.add("fullscreen-playing");
        els.playerOverlay.classList.remove("hidden");
        tuneCurrentChannel();
    }

    function closePlayer() {
        state.playToken++;
        clearTimeout(state.osdTimer);
        stopPlayback();
        els.playerOverlay.classList.add("hidden");
        els.playerLoading.classList.add("hidden");
        els.playerError.classList.add("hidden");
        els.playerOsd.classList.add("hidden");
        document.documentElement.classList.remove("fullscreen-playing");
        document.body.classList.remove("fullscreen-playing");

        // Sync grid focus to the last zapped channel
        const last = state.playerQueue[state.playerIdx];
        if (last) {
            const idx = state.visible.findIndex((c) => c.id === last.id);
            if (idx >= 0) state.gridIdx = idx;
        }
        state.zone = state.visible.length ? "grid" : "sidebar";
        applyFocus();
    }

    function stepPlayerChannel(delta) {
        if (state.playerQueue.length <= 1) {
            flashOSD();
            return;
        }
        state.autoRetried = false;
        state.playerIdx = (state.playerIdx + delta + state.playerQueue.length) % state.playerQueue.length;
        tuneCurrentChannel();
    }

    function togglePlayPause() {
        if (hasAVPlay) {
            try {
                const avplay = window.webapis.avplay;
                if (avplay.getState() === "PLAYING") {
                    avplay.pause();
                    state.playerPaused = true;
                } else {
                    avplay.play();
                    state.playerPaused = false;
                }
            } catch (_) {}
        } else {
            if (els.htmlVideo.paused) els.htmlVideo.play();
            else els.htmlVideo.pause();
        }
        flashOSD();
    }

    // --- Samsung Remote Key Handling ---
    function registerTizenKeys() {
        if (typeof window.tizen !== "undefined" && tizen.tvinputdevice) {
            const keys = [
                "MediaPlayPause", "MediaPlay", "MediaPause", "MediaStop",
                "ChannelUp", "ChannelDown", "ColorF0Red", "ColorF1Green",
            ];
            for (const key of keys) {
                try { tizen.tvinputdevice.registerKey(key); } catch (_) {}
            }
        }
    }

    function toggleAspectMode() {
        state.aspectFill = !state.aspectFill;
        if (hasAVPlay) {
            try {
                window.webapis.avplay.setDisplayMethod(
                    state.aspectFill ? "PLAYER_DISPLAY_MODE_FULL_SCREEN" : "PLAYER_DISPLAY_MODE_LETTER_BOX"
                );
            } catch (_) {}
        } else {
            els.htmlVideo.style.objectFit = state.aspectFill ? "cover" : "contain";
        }
        showToast(state.aspectFill ? "Aspect: Fill (21:9)" : "Aspect: Fit (Original)");
    }

    function isBackKey(e) {
        return e.keyCode === 10009 || e.key === "Escape" || e.key === "XF86Back" ||
            (e.key === "Backspace" && document.activeElement.tagName !== "INPUT");
    }

    function handleKeyDown(e) {
        const activeIsInput = document.activeElement && document.activeElement.tagName === "INPUT";

        // Allow typing inside focused text inputs; ArrowDown/Escape leaves input
        if (activeIsInput) {
            if (e.key === "Escape" || e.keyCode === 10009) {
                e.preventDefault();
                document.activeElement.blur();
                applyFocus();
                return;
            }
            if (e.key === "ArrowDown" || e.key === "ArrowUp") {
                document.activeElement.blur();
            } else {
                return;
            }
        }

        // Fullscreen player keys
        if (state.zone === "player") {
            if (isBackKey(e)) { e.preventDefault(); closePlayer(); return; }
            if (e.key === "ArrowUp" || e.keyCode === 427) { e.preventDefault(); stepPlayerChannel(-1); return; }
            if (e.key === "ArrowDown" || e.keyCode === 428) { e.preventDefault(); stepPlayerChannel(1); return; }
            if (e.key === "ArrowLeft" || e.key === "ArrowRight") { e.preventDefault(); return; }
            if (e.key === "Enter") { e.preventDefault(); flashOSD(); return; }
            if (e.keyCode === 10252 || e.keyCode === 415 || e.keyCode === 19) { e.preventDefault(); togglePlayPause(); return; }
            if (e.keyCode === 403) {
                e.preventDefault();
                toggleFavorite(state.playerQueue[state.playerIdx]);
                flashOSD();
                return;
            }
            if (e.keyCode === 404) {
                e.preventDefault();
                toggleAspectMode();
                return;
            }
            return;
        }

        // Player error overlay keys
        if (state.zone === "player-error") {
            const items = getErrorEls();
            if (isBackKey(e)) { e.preventDefault(); closePlayer(); return; }
            if (e.key === "ArrowLeft") { e.preventDefault(); state.errorIdx = Math.max(0, state.errorIdx - 1); applyFocus(); return; }
            if (e.key === "ArrowRight") { e.preventDefault(); state.errorIdx = Math.min(items.length - 1, state.errorIdx + 1); applyFocus(); return; }
            if (e.key === "ArrowUp" || e.keyCode === 427) { e.preventDefault(); stepPlayerChannel(-1); return; }
            if (e.key === "ArrowDown" || e.keyCode === 428) { e.preventDefault(); stepPlayerChannel(1); return; }
            if (e.key === "Enter") { e.preventDefault(); if (items[state.errorIdx]) items[state.errorIdx].click(); return; }
            return;
        }

        // Country or Settings modal keys
        if (state.zone === "country-modal" || state.zone === "settings-modal") {
            const items = getModalEls(state.zone);
            const cols = getGridCols();
            if (isBackKey(e)) { e.preventDefault(); closeModals(); return; }
            if (state.zone === "country-modal") {
                if (e.key === "ArrowRight") { e.preventDefault(); state.modalIdx = Math.min(items.length - 1, state.modalIdx + 1); applyFocus(); return; }
                if (e.key === "ArrowLeft") { e.preventDefault(); state.modalIdx = Math.max(0, state.modalIdx - 1); applyFocus(); return; }
                if (e.key === "ArrowDown") {
                    e.preventDefault();
                    state.modalIdx = state.modalIdx === 0 ? 1 : Math.min(items.length - 1, state.modalIdx + cols);
                    applyFocus();
                    return;
                }
                if (e.key === "ArrowUp") {
                    e.preventDefault();
                    state.modalIdx = state.modalIdx <= cols ? 0 : state.modalIdx - cols;
                    applyFocus();
                    return;
                }
            } else {
                if (e.key === "ArrowDown" || e.key === "ArrowRight") { e.preventDefault(); state.modalIdx = Math.min(items.length - 1, state.modalIdx + 1); applyFocus(); return; }
                if (e.key === "ArrowUp" || e.key === "ArrowLeft") { e.preventDefault(); state.modalIdx = Math.max(0, state.modalIdx - 1); applyFocus(); return; }
            }
            if (e.key === "Enter") {
                e.preventDefault();
                const el = items[state.modalIdx];
                if (el && el.tagName === "INPUT") el.focus();
                else if (el) el.click();
                return;
            }
            return;
        }

        // Main browse shell
        if (isBackKey(e)) {
            e.preventDefault();
            if (state.zone !== "sidebar") {
                state.zone = "sidebar";
                applyFocus();
            } else if (typeof window.tizen !== "undefined" && tizen.application) {
                tizen.application.getCurrentApplication().exit();
            }
            return;
        }

        // Red button directly toggles favourite on focused grid poster
        if (e.keyCode === 403 && state.zone === "grid" && state.visible[state.gridIdx]) {
            e.preventDefault();
            toggleFavorite(state.visible[state.gridIdx]);
            return;
        }

        // Hold Enter on grid poster directly toggles favourite (never opens on release)
        if (e.key === "Enter" && state.zone === "grid" && state.visible[state.gridIdx]) {
            e.preventDefault();
            if (!e.repeat && !state.enterHoldTimer) {
                state.enterDownAt = Date.now();
                state.suppressEnterUp = false;
                state.enterHoldTimer = setTimeout(() => {
                    state.enterHoldTimer = null;
                    state.suppressEnterUp = true;
                    toggleFavorite(state.visible[state.gridIdx]);
                }, 550);
            }
            return;
        }

        if (state.zone === "sidebar") {
            if (e.key === "ArrowDown") { e.preventDefault(); state.sidebarIdx = Math.min(2, state.sidebarIdx + 1); applyFocus(); }
            else if (e.key === "ArrowUp") { e.preventDefault(); state.sidebarIdx = Math.max(0, state.sidebarIdx - 1); applyFocus(); }
            else if (e.key === "ArrowRight") {
                e.preventDefault();
                state.zone = state.visible.length ? "grid" : "filter";
                applyFocus();
            } else if (e.key === "Enter") {
                e.preventDefault();
                [els.navFavourites, els.navAll, els.navSettings][state.sidebarIdx].click();
            }
        } else if (state.zone === "filter") {
            const items = getVisibleFilterEls();
            if (e.key === "ArrowLeft") {
                e.preventDefault();
                if (state.filterIdx === 0) state.zone = "sidebar";
                else state.filterIdx--;
                applyFocus();
            } else if (e.key === "ArrowRight") {
                e.preventDefault();
                state.filterIdx = Math.min(items.length - 1, state.filterIdx + 1);
                applyFocus();
            } else if (e.key === "ArrowDown") {
                e.preventDefault();
                if (state.visible.length) {
                    state.zone = "grid";
                    applyFocus();
                }
            } else if (e.key === "Enter") {
                e.preventDefault();
                const el = items[state.filterIdx];
                if (el === els.searchInput) el.focus();
                else if (el) el.click();
            }
        } else if (state.zone === "grid") {
            const cols = getGridCols();
            if (e.key === "ArrowRight") {
                e.preventDefault();
                if (state.gridIdx + 1 < state.visible.length) {
                    state.gridIdx++;
                    applyFocus();
                }
            } else if (e.key === "ArrowLeft") {
                e.preventDefault();
                if (state.gridIdx % cols === 0) {
                    state.zone = "sidebar";
                } else {
                    state.gridIdx--;
                }
                applyFocus();
            } else if (e.key === "ArrowDown") {
                e.preventDefault();
                if (state.gridIdx + cols < state.visible.length) {
                    state.gridIdx += cols;
                    applyFocus();
                } else if (state.gridIdx < state.visible.length - 1) {
                    state.gridIdx = state.visible.length - 1;
                    applyFocus();
                }
            } else if (e.key === "ArrowUp") {
                e.preventDefault();
                if (state.gridIdx - cols >= 0) {
                    state.gridIdx -= cols;
                } else {
                    state.zone = "filter";
                }
                applyFocus();
            }
        }
    }

    function handleKeyUp(e) {
        if (e.key === "Enter" && state.zone === "grid") {
            if (state.enterHoldTimer) {
                clearTimeout(state.enterHoldTimer);
                state.enterHoldTimer = null;
            }
            if (state.suppressEnterUp) {
                state.suppressEnterUp = false;
                return;
            }
            if (state.visible[state.gridIdx]) {
                openPlayer(state.visible, state.gridIdx);
            }
        }
    }

    // --- Event Wiring ---
    els.navFavourites.addEventListener("click", () => {
        state.tab = "favorites";
        state.query = "";
        els.searchInput.value = "";
        state.gridIdx = 0;
        refreshView();
    });

    els.navAll.addEventListener("click", () => {
        state.tab = "all";
        state.query = "";
        els.searchInput.value = "";
        state.gridIdx = 0;
        refreshView();
    });

    els.navSettings.addEventListener("click", openSettingsModal);
    els.countryBtn.addEventListener("click", openCountryModal);
    els.countryClose.addEventListener("click", closeModals);
    els.settingsDone.addEventListener("click", closeModals);

    els.skyBtn.addEventListener("click", () => {
        const isSky = state.query.trim().toLowerCase() === "sky";
        state.query = isSky ? "" : "sky";
        els.searchInput.value = state.query;
        state.gridIdx = 0;
        refreshView();
    });

    els.searchInput.addEventListener("input", () => {
        state.query = els.searchInput.value;
        state.gridIdx = 0;
        refreshView();
    });

    els.btnLoadKool.addEventListener("click", loadKoolCatalogue);
    els.btnLoadCustom.addEventListener("click", () => loadCustomCatalogue(els.customSourceInput.value));
    els.btnLoadEpgItaly.addEventListener("click", () => {
        if (window.KoolEPG) {
            els.epgUrlInput.value = window.KoolEPG.DEFAULT_ITALY_EPG;
            loadEPG(window.KoolEPG.DEFAULT_ITALY_EPG, true);
        }
    });
    els.btnLoadEpgCustom.addEventListener("click", () => loadEPG(els.epgUrlInput.value, true));
    els.btnClearEpg.addEventListener("click", clearEPG);
    els.btnExport.addEventListener("click", exportBackup);
    els.btnRestoreMerge.addEventListener("click", () => restoreBackup(false));
    els.btnRestoreReplace.addEventListener("click", () => restoreBackup(true));

    els.errPrev.addEventListener("click", () => stepPlayerChannel(-1));
    els.errRetry.addEventListener("click", () => {
        state.autoRetried = false;
        tuneCurrentChannel();
    });
    els.errNext.addEventListener("click", () => stepPlayerChannel(1));
    els.errBack.addEventListener("click", closePlayer);

    document.addEventListener("keydown", handleKeyDown);
    document.addEventListener("keyup", handleKeyUp);
    document.addEventListener("visibilitychange", () => {
        if (document.hidden && (state.zone === "player" || state.zone === "player-error")) {
            closePlayer();
        }
    });

    // --- Boot ---
    registerTizenKeys();
    loadStoredState();
    refreshView();
    if (state.channels.length === 0) {
        loadKoolCatalogue();
    } else {
        refreshCatalogueIfStale();
    }
    refreshEPGIfConfigured(false);

    setInterval(() => {
        if (state.epgByName) {
            updateHero();
        }
        refreshCatalogueIfStale();
        refreshEPGIfConfigured(false);
    }, 60000);
})();
