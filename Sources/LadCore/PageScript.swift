import Foundation

/// What works inside the tab of YouTube Music, next to the page's own code.
///
/// It presses the page's own buttons and asks the same addresses that the page asks. The sign-in stays in the tab: only names, pictures
/// and times come out.
public enum PageScript {
    /// Changes with every change of the script, so an open tab never keeps an old one.
    public static let version = String(source.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36)
    public static let text = source.replacingOccurrences(of: "__VERSION__", with: version)

    private static let source = #"""
    (function () {
      const old = window.__lad || window.__huk;
      if (old && old.version === '__VERSION__') return 'ready';
      // An older one lets the volume go first, otherwise both would hold it.
      if (old) { old.duck(1); old.fader(1); if (old.dispose) old.dispose(); }
      const one = (s, from) => (from || document).querySelector(s);
      const bar = () => one('ytmusic-player-bar');
      const video = () => one('video');
      const press = s => { const b = one(s, bar() || document); if (!b) return false; (one('button', b) || b).click(); return true; };
      const text = n => n ? n.textContent.trim() : '';
      const picture = (list, size) => { const all = list || []; const fit = all.find(x => (x.width || parseInt(x.sizes) || 0) >= size) || all[all.length - 1]; return fit ? (fit.url || fit.src) : null; };

      // The volume: what the page wants, times the fader of Lad, times the step back during a call.
      let page = null, put = null, fader = 1, duck = 1, goal = 1, until = 0, timer = 0, last = 0;
      const apply = () => { const v = video(); if (!v) return; if (page === null) page = v.volume; v.volume = Math.max(0, Math.min(1, page * fader * duck)); put = v.volume; };
      const heed = e => {
        const v = video(); if (!v || e.target !== v || (fader === 1 && duck === 1 && put === null)) return;
        if (put !== null && Math.abs(v.volume - put) < 0.0005) return;
        page = v.volume; apply();
      };
      const heard = ['volumechange', 'loadstart', 'loadedmetadata', 'loadeddata', 'canplay', 'play', 'playing', 'timeupdate'];
      heard.forEach(k => document.addEventListener(k, heed, true));
      const walk = () => {
        if (goal < 1 && Date.now() > until) goal = 1;
        // By the clock and not by the count of calls: Chrome slows the timers of a hidden tab down.
        const now = Date.now(), step = (now - last) / (goal < duck ? 250 : 900);
        last = now;
        duck = Math.abs(goal - duck) <= step ? goal : duck + Math.sign(goal - duck) * step;
        apply();
        if (duck === goal && goal === 1) { clearInterval(timer); timer = 0; if (fader === 1) { page = null; put = null; } }
      };

      const act = () => one('ytmusic-app');
      const go = endpoint => { act().dispatchEvent(new CustomEvent('yt-navigate', { bubbles: true, composed: true, detail: { endpoint } })); return 'ok'; };

      const secret = () => (document.cookie.match(/(?:^|; )(?:SAPISID|__Secure-3PAPISID)=([^;]+)/) || [])[1];
      const release = () => { for (const s of document.scripts) { const m = s.textContent.match(/"INNERTUBE_CLIENT_VERSION":"([^"]+)"/); if (m) return m[1]; } return '1.20261201.01.00'; };
      const ask = async (where, body) => {
        const headers = { 'Content-Type': 'application/json', 'X-Origin': location.origin }, id = secret();
        if (id) {
          const now = Math.floor(Date.now() / 1000), hash = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(now + ' ' + id + ' ' + location.origin));
          headers.Authorization = 'SAPISIDHASH ' + now + '_' + [...new Uint8Array(hash)].map(x => x.toString(16).padStart(2, '0')).join('');
        }
        const r = await fetch('/youtubei/v1/' + where + '?prettyPrint=false', { method: 'POST', credentials: 'include', headers, body: JSON.stringify({ context: { client: { clientName: 'WEB_REMIX', clientVersion: release() } }, ...body }) });
        if (!r.ok) throw new Error('HTTP ' + r.status);
        return r.json();
      };
      const answers = {};
      const later = (id, promise) => { answers[id] = null; promise.then(x => answers[id] = { ok: x }, e => answers[id] = { problem: String(e && e.message || e) }); return 'ok'; };

      // One <video> holds several tracks in a row, so its own time is not the time of the track.
      const place = () => { const p = one('#progress-bar', bar()), v = video(), n = k => parseFloat(p && p.getAttribute(k)); const now = n('aria-valuenow'), all = n('aria-valuemax');
        return all > 0 ? { now, all } : { now: v.currentTime || 0, all: isFinite(v.duration) ? v.duration : 0 }; };
      // A track with a video has two rows, the song and the video, and the page shows one of them.
      const rows = () => { const pairs = [...document.querySelectorAll('ytmusic-player-queue ytmusic-playlist-panel-video-wrapper-renderer, ytmusic-player-queue ytmusic-player-queue-item')].filter(x => x.tagName !== 'YTMUSIC-PLAYER-QUEUE-ITEM' || !x.closest('ytmusic-playlist-panel-video-wrapper-renderer'));
        return pairs.map(x => { if (x.tagName === 'YTMUSIC-PLAYER-QUEUE-ITEM') return x; const both = [...x.querySelectorAll('ytmusic-player-queue-item')]; return both.find(y => !y.closest('[hidden]')) || both[0]; }).filter(Boolean); };

      window.__lad = {
        version: '__VERSION__',
        state() {
          const v = video(), b = bar(), m = navigator.mediaSession.metadata;
          if (!v || !b) return JSON.stringify(null);
          const title = m ? m.title : text(one('.title', b));
          return JSON.stringify({ title: title || '', artist: m ? m.artist : '', art: m ? picture(m.artwork, 120) : null, isPlaying: !v.paused, time: place().now,
            length: place().all, isLiked: (one('ytmusic-like-button-renderer', b) || b).getAttribute('like-status') === 'LIKE', isLoaded: v.readyState > 0, isSignedIn: !!secret() });
        },
        queue() {
          const all = rows();
          // In a hidden tab the mark of the chosen row comes late, the state of its button does not.
          const live = all.findIndex(x => ['playing', 'paused', 'loading'].includes(x.getAttribute('play-button-state')));
          return JSON.stringify({ current: live >= 0 ? live : all.findIndex(x => x.hasAttribute('selected')), tracks: all.map((x, i) => ({ id: String(i), title: text(one('.song-title', x)), artist: text(one('.byline', x)),
            art: (src => src && src.startsWith('http') ? src : null)((one('img', x) || {}).src), length: text(one('.duration', x)) })) });
        },
        toggle: () => String(press('.play-pause-button')), next: () => String(press('.next-button')), back: () => String(press('.previous-button')),
        like: () => String(press('ytmusic-like-button-renderer .like')),
        shuffle: () => String(press('.shuffle')),
        // After a tab has been shown for the first time, the sound is there but stands still.
        play() { const v = video(); if (v && v.readyState > 0 && v.paused) press('.play-pause-button'); return 'ok'; },
        seek(to) { const v = video(); if (v) v.currentTime += to - place().now; return 'ok'; },
        jump(i) { const x = rows()[i], p = x && one('ytmusic-play-button-renderer', x); if (p) p.click(); return String(!!p); },
        dispose() { clearInterval(timer); heard.forEach(k => document.removeEventListener(k, heed, true)); },
        fader(to) { fader = to; apply(); if (fader === 1 && duck === 1) { page = null; put = null; } return 'ok'; },
        // The app has to repeat it. If it quits in the middle of a call, the music comes back by itself.
        duck(to) { goal = to; until = Date.now() + 15000; if (!timer && goal !== duck) { last = Date.now() - 50; timer = setInterval(walk, 50); walk(); } return 'ok'; },
        playTrack: id => go({ watchEndpoint: { videoId: id, playlistId: 'RDAMVM' + id } }),
        playList: (id, params) => go({ watchPlaylistEndpoint: params ? { playlistId: id, params } : { playlistId: id } }),
        // The rows of the queue do not tell which track they are, so it is looked up by its names: among the songs, then among the videos.
        find: (id, title, artist) => later(id, (async () => {
          for (const params of ['EgWKAQIIAWoKEAkQBRAKEAMQBA==', 'EgWKAQIQAWoKEAkQBRAKEAMQBA==']) {
            const one = same(tracks(await ask('search', { query: title + ' ' + artist.split('•')[0], params })), title, artist);
            if (one) return one.id;
          }
          throw new Error('not found');
        })()),
        search: (id, query) => later(id, ask('search', { query, params: 'EgWKAQIIAWoKEAkQBRAKEAMQBA==' }).then(tracks)),
        lists: id => later(id, ask('browse', { browseId: 'FEmusic_liked_playlists' }).then(playlists)),
        take(id) { const a = answers[id]; if (!a) return ''; delete answers[id]; return JSON.stringify(a); },
      };
      return 'ready';

    """# + parsers + #"""

    })()
    """#

    /// Kept apart to be tested without a browser.
    public static let parsers = #"""
      function every(o, key, out) { if (o && typeof o === 'object') for (const k in o) { if (k === key) out.push(o[k]); else every(o[k], key, out); } return out; }
      function words(t) { return ((t || {}).runs || []).map(r => r.text).join(''); }
      function thumb(o) { const a = every(o, 'thumbnails', [])[0] || []; const fit = a.find(x => x.width >= 60) || a[a.length - 1]; return fit ? fit.url : null; }
      function tracks(j) {
        return every(j, 'musicResponsiveListItemRenderer', []).map(x => {
          const c = (x.flexColumns || []).map(f => words((f.musicResponsiveListItemFlexColumnRenderer || {}).text));
          const id = (x.playlistItemData || {}).videoId || (every(x.overlay, 'watchEndpoint', [])[0] || {}).videoId;
          return id ? { id, title: c[0] || '', artist: c[1] || '', art: thumb(x.thumbnail) } : null;
        }).filter(Boolean);
      }
      function plain(t) { return (t || '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim(); }
      // Another track would start a mix that nobody asked for, so both names have to fit.
      function same(list, title, artist) {
        const name = plain(title), by = plain((artist || '').split('•')[0]);
        return list.find(x => plain(x.title) === name && (!by || plain(x.artist).includes(by))) || null;
      }
      function playlists(j) {
        return every(j, 'musicTwoRowItemRenderer', []).map(x => {
          const id = (every(x.thumbnailOverlay, 'watchPlaylistEndpoint', [])[0] || {}).playlistId;
          const mixed = every(x.menu, 'menuNavigationItemRenderer', []).find(i => (i.icon || {}).iconType === 'MUSIC_SHUFFLE');
          const shuffle = ((((mixed || {}).navigationEndpoint || {}).watchPlaylistEndpoint) || {}).params;
          return id ? { id, shuffle, title: words(x.title), note: words(x.subtitle), art: thumb(x.thumbnailRenderer) } : null;
        }).filter(Boolean);
      }
    """#
}
