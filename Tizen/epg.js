(function (root) {
    "use strict";

    var DEFAULT_ITALY_EPG = "https://epgshare01.online/epgshare01/epg_ripper_IT1.xml.gz";
    var DROP_TOKENS = {
        hd: 1, fhd: 1, uhd: 1, "4k": 1, sd: 1, hevc: 1, h265: 1,
        it: 1, italy: 1, italia: 1
    };

    function normalize(raw) {
        var s = String(raw || "");
        if (s.normalize) {
            s = s.normalize("NFD").replace(/[\u0300-\u036f]/g, "");
        }
        s = s.toLowerCase();
        s = s.replace(/\s*[\(\[][^\)\]]*[\)\]]\s*/g, " ");
        s = s.replace(/\.[a-z]{2,3}$/, "");
        var tokens = s.split(/[^a-z0-9]+/).filter(Boolean);
        while (tokens.length > 1 && DROP_TOKENS[tokens[tokens.length - 1]]) {
            tokens.pop();
        }
        return tokens.join("");
    }

    function parseXMLTVDate(raw) {
        var s = String(raw || "").trim();
        if (s.length < 14) return null;
        var y = parseInt(s.slice(0, 4), 10);
        var mo = parseInt(s.slice(4, 6), 10) - 1;
        var d = parseInt(s.slice(6, 8), 10);
        var h = parseInt(s.slice(8, 10), 10);
        var mi = parseInt(s.slice(10, 12), 10);
        var se = parseInt(s.slice(12, 14), 10);
        if (isNaN(y) || isNaN(mo) || isNaN(d) || isNaN(h) || isNaN(mi) || isNaN(se)) return null;
        var utcMs = Date.UTC(y, mo, d, h, mi, se);
        var rest = s.slice(14).trim();
        if (rest.length >= 5 && (rest[0] === "+" || rest[0] === "-")) {
            var sign = rest[0] === "-" ? -1 : 1;
            var tzH = parseInt(rest.slice(1, 3), 10);
            var tzM = parseInt(rest.slice(3, 5), 10);
            if (!isNaN(tzH) && !isNaN(tzM)) {
                utcMs -= sign * (tzH * 60 + tzM) * 60000;
            }
        }
        return utcMs;
    }

    function decodeEntities(str) {
        return str
            .replace(/&amp;/g, "&")
            .replace(/&lt;/g, "<")
            .replace(/&gt;/g, ">")
            .replace(/&quot;/g, "\"")
            .replace(/&apos;/g, "'")
            .replace(/&#(\d+);/g, function (_, n) { return String.fromCharCode(parseInt(n, 10)); });
    }

    function formatTime(ms) {
        var dt = new Date(ms);
        var hh = dt.getHours();
        var mm = dt.getMinutes();
        return (hh < 10 ? "0" : "") + hh + ":" + (mm < 10 ? "0" : "") + mm;
    }

    // --- Minimal Pure-JS RFC 1952/1951 Gunzip Fallback (for Tizen 5.5 / Chromium 69) ---
    function inflateRaw(src, startOffset) {
        var pos = startOffset;
        var bitBuf = 0;
        var bitCnt = 0;
        var out = new Uint8Array(Math.max(src.length * 4, 65536));
        var outPos = 0;

        function ensureOut(extra) {
            if (outPos + extra <= out.length) return;
            var next = new Uint8Array(Math.max(out.length * 2, outPos + extra + 65536));
            next.set(out.subarray(0, outPos));
            out = next;
        }

        function bits(n) {
            while (bitCnt < n) {
                bitBuf |= (src[pos++] || 0) << bitCnt;
                bitCnt += 8;
            }
            var val = bitBuf & ((1 << n) - 1);
            bitBuf >>>= n;
            bitCnt -= n;
            return val;
        }

        function buildTable(lengths) {
            var maxLen = 0;
            var i;
            for (i = 0; i < lengths.length; i++) if (lengths[i] > maxLen) maxLen = lengths[i];
            var counts = new Int32Array(maxLen + 1);
            for (i = 0; i < lengths.length; i++) if (lengths[i]) counts[lengths[i]]++;
            var offsets = new Int32Array(maxLen + 1);
            var code = 0;
            for (i = 1; i <= maxLen; i++) {
                code = (code + counts[i - 1]) << 1;
                offsets[i] = code;
            }
            var table = new Int32Array(1 << maxLen);
            table.fill(-1);
            for (var sym = 0; sym < lengths.length; sym++) {
                var len = lengths[sym];
                if (!len) continue;
                var c = offsets[len]++;
                var rev = 0;
                for (var b = 0; b < len; b++) rev = (rev << 1) | ((c >>> b) & 1);
                var step = 1 << len;
                var entry = (sym << 5) | len;
                for (var j = rev; j < table.length; j += step) table[j] = entry;
            }
            return { table: table, mask: (1 << maxLen) - 1, maxLen: maxLen };
        }

        function decodeSym(t) {
            while (bitCnt < t.maxLen && pos < src.length) {
                bitBuf |= src[pos++] << bitCnt;
                bitCnt += 8;
            }
            var entry = t.table[bitBuf & t.mask];
            var len = entry & 31;
            bitBuf >>>= len;
            bitCnt -= len;
            return entry >>> 5;
        }

        var LEN_BASE = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258];
        var LEN_EXT  = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0];
        var DIST_BASE = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577];
        var DIST_EXT  = [0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13];
        var CL_ORDER  = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15];

        var fixedLitLens = new Uint8Array(288);
        var i;
        for (i = 0; i <= 143; i++) fixedLitLens[i] = 8;
        for (i = 144; i <= 255; i++) fixedLitLens[i] = 9;
        for (i = 256; i <= 279; i++) fixedLitLens[i] = 7;
        for (i = 280; i <= 287; i++) fixedLitLens[i] = 8;
        var fixedLit = buildTable(fixedLitLens);
        var fixedDistLens = new Uint8Array(32);
        fixedDistLens.fill(5);
        var fixedDist = buildTable(fixedDistLens);

        var bfinal = 0;
        while (!bfinal) {
            bfinal = bits(1);
            var btype = bits(2);
            if (btype === 0) {
                bitBuf = 0; bitCnt = 0;
                var len = src[pos] | (src[pos + 1] << 8);
                pos += 4;
                ensureOut(len);
                out.set(src.subarray(pos, pos + len), outPos);
                pos += len;
                outPos += len;
            } else {
                var litTable, distTable;
                if (btype === 1) {
                    litTable = fixedLit;
                    distTable = fixedDist;
                } else if (btype === 2) {
                    var hlit = bits(5) + 257;
                    var hdist = bits(5) + 1;
                    var hclen = bits(4) + 4;
                    var clLens = new Uint8Array(19);
                    for (i = 0; i < hclen; i++) clLens[CL_ORDER[i]] = bits(3);
                    var clTable = buildTable(clLens);
                    var allLens = new Uint8Array(hlit + hdist);
                    var idx = 0;
                    while (idx < hlit + hdist) {
                        var s = decodeSym(clTable);
                        if (s < 16) {
                            allLens[idx++] = s;
                        } else if (s === 16) {
                            var rep = bits(2) + 3;
                            var prev = allLens[idx - 1];
                            while (rep--) allLens[idx++] = prev;
                        } else if (s === 17) {
                            var rep0 = bits(3) + 3;
                            while (rep0--) allLens[idx++] = 0;
                        } else {
                            var rep1 = bits(7) + 11;
                            while (rep1--) allLens[idx++] = 0;
                        }
                    }
                    litTable = buildTable(allLens.subarray(0, hlit));
                    distTable = buildTable(allLens.subarray(hlit));
                } else {
                    throw new Error("Invalid deflate block");
                }

                while (true) {
                    var sym = decodeSym(litTable);
                    if (sym < 256) {
                        ensureOut(1);
                        out[outPos++] = sym;
                    } else if (sym === 256) {
                        break;
                    } else {
                        var lIdx = sym - 257;
                        var length = LEN_BASE[lIdx] + (LEN_EXT[lIdx] ? bits(LEN_EXT[lIdx]) : 0);
                        var dIdx = decodeSym(distTable);
                        var dist = DIST_BASE[dIdx] + (DIST_EXT[dIdx] ? bits(DIST_EXT[dIdx]) : 0);
                        ensureOut(length);
                        for (var k = 0; k < length; k++) {
                            out[outPos] = out[outPos - dist];
                            outPos++;
                        }
                    }
                }
            }
        }
        return out.subarray(0, outPos);
    }

    function gunzipSync(bytes) {
        if (bytes.length < 10 || bytes[0] !== 0x1f || bytes[1] !== 0x8b) return bytes;
        var flg = bytes[3];
        var offset = 10;
        if (flg & 4) { offset += 2 + (bytes[offset] | (bytes[offset + 1] << 8)); }
        if (flg & 8) { while (bytes[offset++] !== 0 && offset < bytes.length) {} }
        if (flg & 16) { while (bytes[offset++] !== 0 && offset < bytes.length) {} }
        if (flg & 2) { offset += 2; }
        return inflateRaw(bytes, offset);
    }

    async function decompressToText(arrayBuffer) {
        var bytes = new Uint8Array(arrayBuffer);
        var isGzip = bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b;
        if (isGzip && typeof DecompressionStream === "function") {
            try {
                var ds = new DecompressionStream("gzip");
                var stream = new Response(bytes).body.pipeThrough(ds);
                return await new Response(stream).text();
            } catch (_) {
                // Fall back to pure-JS gunzip below
            }
        }
        var raw = isGzip ? gunzipSync(bytes) : bytes;
        return new TextDecoder("utf-8").decode(raw);
    }

    function parseXMLTV(xmlText, nowMs) {
        var now = typeof nowMs === "number" ? nowMs : Date.now();
        var windowStart = now - 2 * 3600000;
        var windowEnd = now + 12 * 3600000;

        var keysByChannelId = Object.create(null);
        var chRe = /<channel\b[^>]*\bid="([^"]+)"[^>]*>([\s\S]*?)<\/channel>/g;
        var dnRe = /<display-name\b[^>]*>([\s\S]*?)<\/display-name>/g;
        var m;
        while ((m = chRe.exec(xmlText)) !== null) {
            var chId = decodeEntities(m[1]);
            var keys = keysByChannelId[chId] || (keysByChannelId[chId] = []);
            var idNorm = normalize(chId);
            if (idNorm && keys.indexOf(idNorm) === -1) keys.push(idNorm);
            dnRe.lastIndex = 0;
            var dm;
            while ((dm = dnRe.exec(m[2])) !== null) {
                var dnNorm = normalize(decodeEntities(dm[1]));
                if (dnNorm && keys.indexOf(dnNorm) === -1) keys.push(dnNorm);
            }
        }

        var progsByChannelId = Object.create(null);
        var pRe = /<programme\b([^>]*)>([\s\S]*?)<\/programme>/g;
        var startRe = /\bstart="([^"]+)"/;
        var stopRe = /\bstop="([^"]+)"/;
        var chanRe = /\bchannel="([^"]+)"/;
        var titleRe = /<title\b[^>]*>([\s\S]*?)<\/title>/;
        while ((m = pRe.exec(xmlText)) !== null) {
            var attrs = m[1];
            var sm = startRe.exec(attrs);
            var em = stopRe.exec(attrs);
            var cm = chanRe.exec(attrs);
            if (!sm || !em || !cm) continue;
            var startMs = parseXMLTVDate(sm[1]);
            var stopMs = parseXMLTVDate(em[1]);
            if (startMs === null || stopMs === null || stopMs <= startMs) continue;
            if (stopMs <= windowStart || startMs >= windowEnd) continue;
            var tm = titleRe.exec(m[2]);
            if (!tm) continue;
            var title = decodeEntities(tm[1]).trim();
            if (!title) continue;
            var cid = decodeEntities(cm[1]);
            if (!progsByChannelId[cid]) progsByChannelId[cid] = [];
            progsByChannelId[cid].push({ title: title, start: startMs, stop: stopMs });
        }

        var byName = Object.create(null);
        var count = 0;
        var cids = Object.keys(progsByChannelId);
        for (var i = 0; i < cids.length; i++) {
            var id = cids[i];
            var list = progsByChannelId[id];
            list.sort(function (a, b) { return a.start - b.start; });
            var klist = keysByChannelId[id] || [normalize(id)];
            for (var j = 0; j < klist.length; j++) {
                var k = klist[j];
                if (k && !byName[k]) {
                    byName[k] = list;
                    count++;
                }
            }
        }
        return { byName: byName, count: count };
    }

    function nowNext(byName, channelName, nowMs) {
        if (!byName) return null;
        var key = normalize(channelName);
        var list = byName[key];
        if (!list || !list.length) return null;
        var now = typeof nowMs === "number" ? nowMs : Date.now();
        for (var i = 0; i < list.length; i++) {
            var p = list[i];
            if (p.start <= now && now < p.stop) {
                var pct = Math.max(0, Math.min(1, (now - p.start) / (p.stop - p.start)));
                var next = i + 1 < list.length ? list[i + 1] : null;
                return {
                    now: { title: p.title, timeRange: formatTime(p.start) + " – " + formatTime(p.stop), progress: pct },
                    next: next ? { title: next.title, timeRange: formatTime(next.start) + " – " + formatTime(next.stop) } : null
                };
            }
        }
        return null;
    }

    root.KoolEPG = {
        DEFAULT_ITALY_EPG: DEFAULT_ITALY_EPG,
        normalize: normalize,
        parseXMLTVDate: parseXMLTVDate,
        gunzipSync: gunzipSync,
        decompressToText: decompressToText,
        parseXMLTV: parseXMLTV,
        nowNext: nowNext
    };
})(typeof window !== "undefined" ? window : globalThis);
