(function install() {
  if (window.__mvMedia) return window.__mvMedia.snapshot();
  const style = document.createElement('style');
  style.textContent = `html.mv-media-pip,html.mv-media-pip body{overflow:hidden!important;background:#000!important}
    html.mv-media-pip body *{visibility:hidden!important;transform:none!important}
    html.mv-media-pip video,html.mv-media-pip iframe.mv-media-frame{visibility:visible!important;position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;border:0!important;object-fit:contain!important;z-index:2147483647!important}`;
  style.textContent += `
    .mv-media-artwork{display:none!important}
    html.mv-media-pip .mv-media-artwork:not([hidden]){display:block!important;visibility:visible!important;position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;object-fit:contain!important;background:#000!important;z-index:2147483647!important}`;
  if (document.documentElement) document.documentElement.appendChild(style);
  else document.addEventListener('DOMContentLoaded', () => document.documentElement.appendChild(style), {once: true});
  let selected;
  let pipDimensions;
  let pipActive = false;
  let fullscreenExit;
  let playbackCommand = 0;
  let artworkImage;
  const spotify = location.hostname === 'open.spotify.com';
  const spotifyControls = new Map();
  let spotifyStore;
  let spotifySong;
  const tracked = new WeakSet();
  const mediaRefs = new Set();
  if (spotify) {
    const play = HTMLMediaElement.prototype.play;
    // Spotify keeps its audio outside the DOM; observe play without retaining retired players.
    HTMLMediaElement.prototype.play = function(...args) {
      if (!tracked.has(this)) {
        tracked.add(this);
        mediaRefs.add(new WeakRef(this));
      }
      return play.apply(this, args);
    };
  }
  const frameStates = new WeakMap();
  let selectedFrame;
  function send(frame, type, value) {
    frame.contentWindow?.postMessage({__mvMedia: type, value}, '*');
  }
  window.addEventListener('message', event => {
    const message = event.data;
    if (!message || typeof message !== 'object') return;
    if (event.source === window.parent && window.parent !== window) {
      if (message.__mvMedia === 'snapshot') {
        window.parent.postMessage({__mvMedia: 'state', value: window.__mvMedia.snapshot()}, '*');
        if (typeof message.value === 'boolean' && message.value !== pipActive) window.__mvMedia.pip(message.value);
      } else if (message.__mvMedia === 'command' && ['play', 'pause', 'stop', 'next', 'previous'].includes(message.value)) {
        window.__mvMedia.command(message.value);
      } else if (message.__mvMedia === 'pip' && typeof message.value === 'boolean') {
        window.__mvMedia.pip(message.value);
      }
      return;
    }
    if (message.__mvMedia !== 'state') return;
    const frame = [...document.querySelectorAll('iframe')].find(frame => frame.contentWindow === event.source);
    const value = message.value;
    if (!frame || !value || typeof value !== 'object' ||
        !['available', 'playing', 'video', 'next', 'previous'].every(key => typeof value[key] === 'boolean')) return;
    const state = {};
    for (const key of ['available', 'playing', 'video', 'next', 'previous']) state[key] = value[key];
    state.pip = value.pip === true || value.video;
    for (const key of ['aspectRatio', 'position', 'duration']) state[key] = Number.isFinite(value[key]) ? value[key] : 0;
    for (const key of ['title', 'artist', 'artwork']) state[key] = typeof value[key] === 'string' ? value[key].slice(0, key === 'artwork' ? 2048 : 200) : '';
    frameStates.set(frame, {state, at: Date.now()});
  });
  function spotifyPlayback() {
    if (!spotify) return null;
    try {
      if (!spotifyStore) {
        // shortcut: Spotify's React provider owns playback even when its UI is unmounted; revisit if its store changes.
        for (const element of [...document.querySelectorAll('[data-testid]')].slice(0, 16)) {
          const key = Object.keys(element).find(key => key.startsWith('__reactFiber$'));
          let fiber = element[key];
          for (let depth = 0; fiber && depth < 100; depth++, fiber = fiber.return) {
            const store = fiber.memoizedProps?.value?.store;
            if (typeof store?.getState === 'function' && typeof store.dispatch === 'function') {
              spotifyStore = store;
              break;
            }
          }
          if (spotifyStore) break;
        }
      }
      return spotifyStore?.getState()?.playback?.current;
    } catch (_) { return null; }
  }
  function coverImage() {
    if (location.hostname === 'music.youtube.com') return document.querySelector('ytmusic-player #song-image img');
    if (spotify) {
      const image = spotifyPlayback()?.track_window?.current_track?.album?.images?.[0];
      if (typeof image?.url === 'string' && image.url.startsWith('https://i.scdn.co/')) {
        return {currentSrc: image.url, naturalWidth: image.width || 1, naturalHeight: image.height || 1};
      }
      const background = document.querySelector('[data-testid="npv-cover-art"]')?.style.backgroundImage;
      const src = background?.match(/^url\(["']?(.*?)["']?\)$/)?.[1];
      if (src) return {currentSrc: src, naturalWidth: 1, naturalHeight: 1};
      const cover = document.querySelector('[data-testid="floating-now-playing-bar"] img, [data-testid="now-playing-widget"] img');
      return cover?.currentSrc ? cover : spotifySong?.cover;
    }
    return null;
  }
  function visual(el) {
    const hasFrames = el?.videoWidth > 0 && el?.videoHeight > 0;
    const cover = !hasFrames ? coverImage() : null;
    if (pipActive && cover?.currentSrc && !artworkImage) {
      artworkImage = document.createElement('img');
      artworkImage.className = 'mv-media-artwork';
      artworkImage.alt = '';
      document.documentElement.appendChild(artworkImage);
    }
    if (artworkImage) {
      artworkImage.hidden = !pipActive || !cover?.currentSrc;
      if (cover?.currentSrc && artworkImage.src !== cover.currentSrc) artworkImage.src = cover.currentSrc;
    }
    return hasFrames ? el.videoWidth / el.videoHeight
      : cover?.naturalWidth > 0 && cover?.naturalHeight > 0 ? cover.naturalWidth / cover.naturalHeight : 16 / 9;
  }
  function mediaItems() {
    const items = new Set(document.querySelectorAll('video,audio'));
    for (const ref of mediaRefs) {
      const item = ref.deref();
      if (item) items.add(item);
      else mediaRefs.delete(ref);
    }
    return [...items];
  }
  function media() {
    if ((selected?.isConnected || tracked.has(selected)) && !selected.ended && !selected.paused) return selected;
    const items = mediaItems();
    selected = items.find(el => !el.paused && !el.ended) || items.find(el => el.readyState > 0);
    return selected;
  }
  function skipButton(action) {
    if (spotify) {
      const disallowed = spotifyPlayback()?.disallows?.[action === 'next' ? 'skipping_next' : 'skipping_prev'] === true;
      const button = document.querySelector(action === 'next'
        ? '[data-testid="npv-skip-forward-button"]' : '[data-testid="npv-skip-previous-button"]');
      if (button) {
        const enabled = !disallowed && !button.disabled && button.getAttribute('aria-disabled') !== 'true';
        // shortcut: retain Spotify's React dispatch while controls are unmounted; revisit if its UI framework changes.
        const props = Object.keys(button).find(key => key.startsWith('__reactProps$'));
        const invoke = button[props]?.onClick;
        spotifyControls.set(action, {enabled, invoke: typeof invoke === 'function' ? invoke : null});
        return enabled ? button : null;
      }
      const control = spotifyControls.get(action);
      return !disallowed && control?.enabled && control.invoke ? {click: () => control.invoke()} : null;
    }
    const selectors = action === 'next'
      ? ['ytmusic-player-bar .next-button', '.ytp-next-button', 'button.player-middle-controls-prev-next-button[aria-label="Next video"]']
      : ['ytmusic-player-bar .previous-button', '.ytp-prev-button', 'button.player-middle-controls-prev-next-button[aria-label="Previous video"]'];
    return selectors.map(selector => document.querySelector(selector))
      .find(button => button && !button.disabled && button.getAttribute('aria-disabled') !== 'true');
  }
  window.__mvMedia = {
    snapshot() {
      const el = media();
      if (spotify && (spotifySong?.media !== el || spotifySong?.source !== el?.currentSrc)) {
        spotifySong = {media: el, source: el?.currentSrc};
      }
      const metadata = navigator.mediaSession?.metadata;
      const youtube = location.hostname === 'youtube.com' || location.hostname.endsWith('.youtube.com');
      const music = location.hostname === 'music.youtube.com';
      const track = spotifyPlayback()?.track_window?.current_track;
      const data = youtube ? document.querySelector('#movie_player')?.getVideoData?.() : null;
      const player = spotify ? document.querySelector('[data-testid="npv-metadata-container"]') ||
        document.querySelector('[data-testid="floating-now-playing-bar"], [data-testid="now-playing-widget"]') : null;
      const title = (typeof track?.name === 'string' ? track.name : '') || (music ? document.querySelector('ytmusic-player-bar .title')
        : player?.querySelector('[data-testid="context-item-info-title"], a[href^="/track/"], span'))?.textContent?.trim();
      const artist = (Array.isArray(track?.artists) ? track.artists.map(artist => artist?.name).filter(name => typeof name === 'string').join(', ') : '') ||
        (music ? document.querySelector('ytmusic-player-bar .byline')
        : player?.querySelector('[data-testid="context-item-info-artist"], a[href^="/artist/"], span[data-encore-id="text"]'))?.textContent?.trim();
      const image = coverImage();
      if (spotify && el) {
        // Spotify unmounts now playing at PiP sizes; retain it only for this media source.
        spotifySong ??= {media: el, source: el.currentSrc};
        if (title || metadata?.title) spotifySong.title = title || metadata.title;
        if (artist || metadata?.artist) spotifySong.artist = artist || metadata.artist;
        if (image?.currentSrc) spotifySong.cover = {
          currentSrc: image.currentSrc, naturalWidth: image.naturalWidth || 1, naturalHeight: image.naturalHeight || 1,
        };
      }
      const cover = image?.currentSrc;
      const thumbnail = /^[\w-]{11}$/.test(data?.video_id || '')
        ? `https://i.ytimg.com/vi/${data.video_id}/hqdefault.jpg` : '';
      const local = {
        available: !!el,
        playing: !!el && !el.paused && !el.ended,
        aspectRatio: visual(el),
        video: el?.tagName === 'VIDEO',
        pip: el?.tagName === 'VIDEO' || (!!el && !!cover),
        next: !!skipButton('next'),
        previous: !!skipButton('previous'),
        title: String(title || metadata?.title || spotifySong?.title || data?.title || document.title || 'Muan').slice(0, 200),
        artist: String(artist || metadata?.artist || spotifySong?.artist || data?.author || '').slice(0, 200),
        artwork: String(cover || metadata?.artwork?.[0]?.src || thumbnail || '').slice(0, 2048),
        position: Number.isFinite(el?.currentTime) ? el.currentTime : 0,
        duration: Number.isFinite(el?.duration) ? el.duration : 0,
      };
      const frames = [...document.querySelectorAll('iframe')];
      for (const frame of frames) send(frame, 'snapshot', pipActive && frame === selectedFrame);
      const available = frames.filter(frame => {
        const value = frameStates.get(frame);
        return value && Date.now() - value.at < 3000 && value.state.available;
      });
      const previousFrame = selectedFrame;
      selectedFrame = !local.playing && (available.find(frame => frameStates.get(frame).state.playing) ||
        (!local.available && available[0]));
      if (pipActive && previousFrame !== selectedFrame) window.__mvMedia.pip(true);
      return selectedFrame ? frameStates.get(selectedFrame).state : local;
    },
    async screenOff(resume) {
      if (!document.fullscreenElement || fullscreenExit) return;
      const el = media();
      const command = playbackCommand;
      // The native fullscreen view becomes hidden on lock, unlike the inline WebView.
      fullscreenExit = document.exitFullscreen().catch(() => {});
      await fullscreenExit;
      fullscreenExit = undefined;
      if (resume && command === playbackCommand && !document.fullscreenElement && el?.paused && !el.ended && media() === el) {
        await el.play().catch(() => {});
      }
    },
    command(action) {
      if (!['play', 'pause', 'stop', 'next', 'previous'].includes(action)) return;
      const command = ++playbackCommand;
      if (action === 'play' && fullscreenExit) {
        fullscreenExit.then(() => {
          if (command === playbackCommand) window.__mvMedia.command(action);
        });
        return;
      }
      const el = media();
      if (action === 'pause' || action === 'stop') {
        for (const item of mediaItems()) item.pause();
        for (const frame of document.querySelectorAll('iframe')) send(frame, 'command', action);
      } else if (selectedFrame) {
        send(selectedFrame, 'command', action);
      } else if (action === 'play') {
        if (el) el.play().catch(() => {});
      } else if (action === 'next' || action === 'previous') {
        skipButton(action)?.click();
      }
    },
    pip(active) {
      pipActive = active;
      visual(media());
      document.documentElement.classList.toggle('mv-media-pip', active);
      for (const frame of document.querySelectorAll('iframe')) {
        const show = active && frame === selectedFrame;
        frame.classList.toggle('mv-media-frame', show);
        send(frame, 'pip', show);
      }
      // shortcut: YouTube infers browser PiP from window size; revisit if its detection changes.
      if (location.hostname === 'youtube.com' || location.hostname.endsWith('.youtube.com')) {
        if (active && !pipDimensions) {
          pipDimensions = ['outerWidth', 'outerHeight'].map(key => Object.getOwnPropertyDescriptor(window, key));
          Object.defineProperty(window, 'outerWidth', {configurable: true, get: () => screen.width});
          Object.defineProperty(window, 'outerHeight', {configurable: true, get: () => screen.height});
        } else if (!active && pipDimensions) {
          ['outerWidth', 'outerHeight'].forEach((key, index) => {
            if (pipDimensions[index]) Object.defineProperty(window, key, pipDimensions[index]);
            else delete window[key];
          });
          pipDimensions = undefined;
        }
        window.dispatchEvent(new Event('resize'));
      }
    },
  };
  return window.__mvMedia.snapshot();
})();
