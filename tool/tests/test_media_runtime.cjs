const {test} = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const source = fs.readFileSync('assets/runtime/media_runtime.js', 'utf8');
function fixture(nextSelector = '.ytp-next-button', configure = () => {}) {
  let plays=0, pauses=0, nextClicks=0, styles=0;
  const classes = new Set();
  const video={isConnected:true,ended:false,paused:false,readyState:4,tagName:'VIDEO',currentTime:12,duration:120,
    play(){plays++;this.paused=false;return Promise.resolve();},pause(){pauses++;this.paused=true;}};
  const next={disabled:false,getAttribute:()=>null,getClientRects:()=>[{}],click:()=>nextClicks++};
  const env={window:{outerWidth:228,outerHeight:128,dispatchEvent(){}},location:{hostname:"m.youtube.com"},screen:{width:1080,height:2400},Event:class {constructor(type){this.type=type;}},navigator:{mediaSession:{metadata:{title:'Test song',artist:'Artist'}}},document:{
    title:'Page',createElement:()=>({}),documentElement:{appendChild(){styles++;},classList:{toggle(name,on){if(on)classes.add(name);else classes.delete(name);}}},
    querySelectorAll:selector=>selector==='video,audio'?[video]:[],querySelector:selector=>selector===nextSelector?next:null,
  }};
  const listeners = new Map();
  env.window.parent = env.window;
  env.window.addEventListener = (type, callback) => listeners.set(type, callback);
  configure(env, video);
  vm.createContext(env);
  vm.runInContext(source,env);
  return {env,video,next,classes,listeners,stats:()=>({plays,pauses,nextClicks,styles}),api:env.window.__mvMedia};
}
test('media controls report real capabilities, respect disabled buttons and pause without replay',()=>{
  const {api,video,next,stats}=fixture();
  assert.equal(api.snapshot().playing,true);
  assert.equal(api.snapshot().next,true);
  assert.equal(api.snapshot().previous,false);
  api.command('next');assert.equal(stats().nextClicks,1);
  next.disabled=true;
  assert.equal(api.snapshot().next,false);
  api.command('next');assert.equal(stats().nextClicks,1);
  api.command('pause');api.snapshot();assert.equal(video.paused,true);assert.equal(stats().plays,0);
  api.command('play');assert.equal(video.paused,false);assert.equal(stats().plays,1);
  api.command('stop');assert.equal(video.paused,true);
});
test('runtime is idempotent and PiP restores page styling; invalid times stay finite',()=>{
  const {env,api,video,classes,stats}=fixture();
  vm.runInContext(source,env);assert.equal(stats().styles,1);
  api.pip(true);assert(classes.has('mv-media-pip'));
  api.pip(false);assert(!classes.has('mv-media-pip'));
  video.duration=Infinity;video.currentTime=NaN;
  assert.equal(api.snapshot().duration,0);assert.equal(api.snapshot().position,0);
});

test('mobile YouTube skip buttons remain available when player controls are hidden',()=>{
  const {api,next,stats}=fixture('button.player-middle-controls-prev-next-button[aria-label="Next video"]');
  assert.equal(api.snapshot().next,true);
  next.getClientRects=()=>[];
  assert.equal(api.snapshot().next,true);
  api.command('next');assert.equal(stats().nextClicks,1);
  next.disabled=true;
  assert.equal(api.snapshot().next,false);
});

test('native PiP keeps YouTube resize detection from pausing playback and restores dimensions',()=>{
  const {env,api}=fixture();
  api.pip(true);
  assert.equal(env.window.outerWidth,1080);
  assert.equal(env.window.outerHeight,2400);
  api.pip(true);
  api.pip(false);
  assert.equal(env.window.outerWidth,228);
  assert.equal(env.window.outerHeight,128);
  env.location.hostname='example.com';
  api.pip(true);
  assert.equal(env.window.outerWidth,228);
});

test('YouTube Music audio uses square artwork and switches to real video dimensions',()=>{
  const {env,api,video}=fixture();
  env.location.hostname='music.youtube.com';
  video.videoWidth=0;video.videoHeight=0;
  const cover={currentSrc:'https://example.com/cover.jpg',naturalWidth:544,naturalHeight:544};
  const overlay={src:'',hidden:true};
  env.document.createElement=()=>overlay;
  env.document.querySelector=selector=>selector==='ytmusic-player #song-image img'?cover:null;
  assert.equal(api.snapshot().aspectRatio,1);
  api.pip(true);
  assert.equal(overlay.src,cover.currentSrc);
  assert.equal(overlay.hidden,false);
  cover.currentSrc='https://example.com/next.jpg';api.snapshot();
  assert.equal(overlay.src,cover.currentSrc);
  video.videoWidth=1920;video.videoHeight=1080;
  assert.equal(api.snapshot().aspectRatio,16/9);
  assert.equal(overlay.hidden,true);
  api.pip(false);assert.equal(overlay.hidden,true);
});

test('YouTube metadata includes current media title, author and thumbnail without browser metadata',()=>{
  const {env,api}=fixture();
  env.navigator.mediaSession.metadata=null;
  env.document.querySelector=selector=>selector==='#movie_player'?{getVideoData:()=>({title:'Video title',author:'Channel',video_id:'abcdefghijk'})}:null;
  const state=api.snapshot();
  assert.equal(state.title,'Video title');
  assert.equal(state.artist,'Channel');
  assert.equal(state.artwork,'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg');
  env.location.hostname='example.com';
  assert.equal(api.snapshot().artwork,'');
});
test('Music uses song labels and cover instead of the generic page title',()=>{
  const {env,api}=fixture();
  env.location.hostname='music.youtube.com';env.navigator.mediaSession.metadata=null;
  const nodes={
    'ytmusic-player-bar .title':{textContent:'Song title'},
    'ytmusic-player-bar .byline':{textContent:'Artist name'},
    'ytmusic-player #song-image img':{currentSrc:'https://example.com/art.jpg'},
  };
  env.document.querySelector=selector=>nodes[selector]||null;
  const state=api.snapshot();
  assert.equal(state.title,'Song title');assert.equal(state.artist,'Artist name');
  assert.equal(state.artwork,'https://example.com/art.jpg');
});

function frameTree(depth) {
  const queue = [];
  const nodes = Array.from({length: depth + 1}, (_, index) => fixture(undefined, (env, video) => {
    env.location.hostname = `frame${index}.example`;
    if (index < depth) env.document.querySelectorAll = () => [];
    video.videoWidth = 1920; video.videoHeight = 1080;
  }));
  const frames = [];
  for (let i = 0; i < depth; i++) {
    const parent = nodes[i], child = nodes[i + 1], classes = new Set();
    const frame = {isConnected: true, classList: {toggle(name, active) {
      if (active) classes.add(name); else classes.delete(name);
    }}, contentWindow: {postMessage(data) {
      queue.push(() => child.listeners.get('message')?.({source: child.env.window.parent, data: structuredClone(data)}));
    }}};
    child.env.window.parent = {postMessage(data) {
      queue.push(() => parent.listeners.get('message')?.({source: frame.contentWindow, data: structuredClone(data)}));
    }};
    parent.env.document.querySelectorAll = selector => selector === 'iframe' && frame.isConnected ? [frame] : [];
    frames.push({frame, classes});
  }
  const flush = () => { let count = 0; while (queue.length) {
    assert(++count < 100, 'frame messaging must settle'); queue.shift()();
  }};
  const poll = () => { for (let i = 0; i <= depth + 1; i++) { nodes[0].api.snapshot(); flush(); }
    return nodes[0].api.snapshot(); };
  return {nodes, frames, flush, poll};
}

test('native snapshot detects a playing video in a nested cross-origin iframe', () => {
  const {poll} = frameTree(2);
  const state = poll();
  assert.equal(state.available, true);
  assert.equal(state.playing, true);
  assert.equal(state.video, true);
  assert.equal(state.aspectRatio, 16 / 9);
});

test('PiP pause, play and stop reach the nested player and restore every frame', () => {
  const {nodes, frames, poll, flush} = frameTree(2);
  poll();
  nodes[0].api.command('pause'); flush();
  assert.equal(nodes[2].video.paused, true);
  poll(); nodes[0].api.command('play'); flush();
  assert.equal(nodes[2].video.paused, false);
  nodes[0].api.pip(true); flush();
  for (const node of nodes) assert(node.classes.has('mv-media-pip'));
  for (const {classes} of frames) assert(classes.has('mv-media-frame'));
  nodes[0].api.pip(false); flush();
  for (const node of nodes) assert(!node.classes.has('mv-media-pip'));
  for (const {classes} of frames) assert(!classes.has('mv-media-frame'));
  nodes[0].api.command('stop'); flush();
  assert.equal(nodes[2].video.paused, true);
});

test('removed and stale frames stop reporting playback; unrelated windows cannot supply state or commands', () => {
  const {nodes, frames, poll} = frameTree(1);
  assert.equal(poll().playing, true);
  const root = nodes[0];
  root.listeners.get('message')({source: {}, data: {__mvMedia: 'command', value: 'pause'}});
  assert.equal(nodes[1].video.paused, false);
  const state = {...root.api.snapshot(), title: 'Untrusted'};
  root.listeners.get('message')({source: {}, data: {__mvMedia: 'state', value: state}});
  assert.notEqual(root.api.snapshot().title, 'Untrusted');
  frames[0].frame.isConnected = false;
  assert.equal(root.api.snapshot().playing, false);
  frames[0].frame.isConnected = true;
  root.env.Date = class extends Date { static now() { return Date.now() + 4000; } };
  assert.equal(root.api.snapshot().playing, false);
});

test('malformed child snapshots cannot enable playback or pass unsafe fields to native', () => {
  const {nodes, frames} = frameTree(1);
  const root = nodes[0], source = frames[0].frame.contentWindow;
  root.listeners.get('message')({source, data: {__mvMedia: 'state', value: {playing: 'true'}}});
  assert.equal(root.api.snapshot().playing, false);
  root.listeners.get('message')({source, data: {__mvMedia: 'state', value: {
    available: true, playing: true, video: true, next: false, previous: false,
    title: 'x'.repeat(500), artist: {}, artwork: 'x'.repeat(3000),
    aspectRatio: Infinity, position: NaN, duration: {}, nativeCommand: 'arbitrary',
  }}});
  const state = root.api.snapshot();
  assert.equal(state.playing, true);
  assert.equal(state.title.length, 200);
  assert.equal(state.artist, '');
  assert.equal(state.artwork.length, 2048);
  assert.equal(state.aspectRatio, 0);
  assert.equal(state.position, 0);
  assert.equal(state.duration, 0);
  assert.equal(state.nativeCommand, undefined);
});

test('document-start injection waits to insert styling and installs once', () => {
  let load, original;
  const {env, stats} = fixture(undefined, env => {
    original = env.document.documentElement;
    env.document.documentElement = null;
    env.document.addEventListener = (type, callback) => {
      assert.equal(type, 'DOMContentLoaded'); load = callback;
    };
  });
  assert.equal(stats().styles, 0);
  env.document.documentElement = original;
  load();
  assert.equal(env.window.__mvMedia.snapshot().playing, true);
  vm.runInContext(source, env);
  assert.equal(stats().styles, 1);
});

test('PiP follows playback back to the main page without leaving the iframe visible', () => {
  const {nodes, frames, poll, flush} = frameTree(1);
  poll(); nodes[0].api.pip(true); flush();
  assert(frames[0].classes.has('mv-media-frame'));
  nodes[0].env.document.querySelectorAll = selector => selector === 'iframe' ? [frames[0].frame]
    : selector === 'video,audio' ? [nodes[0].video] : [];
  poll(); flush();
  assert(!frames[0].classes.has('mv-media-frame'));
  assert(!nodes[1].classes.has('mv-media-pip'));
  assert(nodes[0].classes.has('mv-media-pip'));
});

function spotifyFixture(configure = () => {}) {
  return fixture(undefined, env => {
    env.location.hostname = 'open.spotify.com';
    env.navigator.mediaSession = undefined;
    env.document.querySelectorAll = () => [];
    env.HTMLMediaElement = class {
      constructor() {
        Object.assign(this, {tagName: 'AUDIO', isConnected: false, paused: true,
          ended: false, readyState: 4, currentTime: 30, duration: 180});
      }
      play() { this.paused = false; return Promise.resolve(); }
      pause() { this.paused = true; }
    };
    configure(env);
  });
}

test('Spotify detached audio reports playback and responds to pause, resume and stop', async () => {
  const {env, api, stats} = spotifyFixture();
  const audio = new env.HTMLMediaElement();
  const originalNodes = env.document.querySelectorAll('video,audio');
  await audio.play();
  const state = api.snapshot();
  assert.equal(state.available, true);
  assert.equal(state.playing, true);
  assert.equal(state.video, false);
  assert.equal(state.position, 30);
  assert.equal(state.duration, 180);
  assert.equal(env.document.querySelectorAll('video,audio').length, originalNodes.length);
  api.command('pause');
  assert.equal(audio.paused, true);
  assert.equal(api.snapshot().playing, false);
  api.command('play');
  assert.equal(audio.paused, false);
  api.command('stop');
  assert.equal(audio.paused, true);
  vm.runInContext(source, env);
  assert.equal(stats().styles, 1);
  assert.equal(api.snapshot().available, true);
});


test('Spotify audio started before DOMContentLoaded is still detected', async () => {
  let load, original;
  const {env} = spotifyFixture(env => {
    original = env.document.documentElement;
    env.document.documentElement = null;
    env.document.addEventListener = (type, callback) => {
      assert.equal(type, 'DOMContentLoaded'); load = callback;
    };
  });
  const audio = new env.HTMLMediaElement();
  await audio.play();
  env.document.documentElement = original;
  load();
  assert.equal(env.window.__mvMedia.snapshot().playing, true);
});

test('Spotify uses the current song artwork for square PiP while remaining audio media', async () => {
  const {env, api} = spotifyFixture();
  const audio = new env.HTMLMediaElement();
  await audio.play();
  const cover = {currentSrc: 'https://i.scdn.co/image/cover', naturalWidth: 640, naturalHeight: 640};
  const labels = {title: 'จำเก่ง (Slipped Your Mind)', artist: 'F.HERO, Tilly Birds'};
  const player = {querySelector(selector) {
    if (selector.includes('context-item-info-title')) return {textContent: labels.title};
    if (selector.includes('context-item-info-artist')) return {textContent: labels.artist};
    return null;
  }};
  env.document.querySelector = selector => selector.includes('floating-now-playing-bar')
    ? (selector.includes(' img') ? cover : player) : null;
  const overlay = {src: '', hidden: true};
  env.document.createElement = () => overlay;
  const state = api.snapshot();
  assert.equal(state.video, false);
  assert.equal(state.pip, true);
  assert.equal(state.aspectRatio, 1);
  assert.equal(state.title, labels.title);
  assert.equal(state.artist, labels.artist);
  assert.equal(state.artwork, cover.currentSrc);
  api.pip(true);
  assert.equal(overlay.hidden, false);
  assert.equal(overlay.src, cover.currentSrc);
  cover.currentSrc = 'https://i.scdn.co/image/next'; labels.title = 'Next song';
  assert.equal(api.snapshot().title, 'Next song');
  assert.equal(overlay.src, cover.currentSrc);
  api.pip(false);
  assert.equal(overlay.hidden, true);
  env.document.querySelector = () => null;
  assert.equal(api.snapshot().pip, true);
  assert.equal(api.snapshot().playing, true);
});

test('Spotify play retains browser rejection behavior and does not claim failed playback', async () => {
  const error = new Error('Playback blocked');
  const promise = Promise.reject(error);
  const {env, api} = spotifyFixture(env => {
    env.HTMLMediaElement.prototype.play = () => promise;
  });
  const audio = new env.HTMLMediaElement();
  assert.equal(audio.play(), promise);
  await assert.rejects(promise, /Playback blocked/);
  assert.equal(api.snapshot().playing, false);
  assert.equal(api.snapshot().pip, false);
});

test('Spotify pause stops every observed audio instance, including an outgoing track', async () => {
  const {env, api} = spotifyFixture();
  const outgoing = new env.HTMLMediaElement(), current = new env.HTMLMediaElement();
  await outgoing.play(); await current.play();
  api.command('pause');
  assert.equal(outgoing.paused, true);
  assert.equal(current.paused, true);
  assert.equal(api.snapshot().playing, false);
});

test('Spotify full player keeps the current background cover and song metadata in PiP', async () => {
  const {env, api} = spotifyFixture();
  const audio = new env.HTMLMediaElement();
  await audio.play();
  const cover = {style: {backgroundImage: 'url("https://i.scdn.co/image/current-track")'}};
  const player = {querySelector(selector) {
    if (selector.includes('/track/')) return {textContent: 'แก้บน'};
    if (selector.includes('/artist/')) return {textContent: 'Kantong Tungngern'};
    return null;
  }};
  env.document.querySelector = selector => {
    if (selector === '[data-testid="npv-cover-art"]') return cover;
    if (selector.includes('npv-metadata-container')) return player;
    return null;
  };
  const overlay = {src: '', hidden: true};
  env.document.createElement = () => overlay;
  const state = api.snapshot();
  assert.equal(state.pip, true);
  assert.equal(state.aspectRatio, 1);
  assert.equal(state.title, 'แก้บน');
  assert.equal(state.artist, 'Kantong Tungngern');
  assert.equal(state.artwork, 'https://i.scdn.co/image/current-track');
  api.pip(true);
  assert.equal(overlay.hidden, false);
  assert.equal(overlay.src, state.artwork);
  cover.style.backgroundImage = 'url("https://i.scdn.co/image/next-track")';
  api.snapshot();
  assert.equal(overlay.hidden, false);
  assert.equal(overlay.src, 'https://i.scdn.co/image/next-track');
});

test('Spotify keeps now playing when browsing removes the player, but clears it for a different audio source', async () => {
  const {env, api} = spotifyFixture();
  const audio = new env.HTMLMediaElement();
  audio.currentSrc = 'blob:spotify/current';
  await audio.play();
  const cover = {currentSrc: 'https://i.scdn.co/image/current', naturalWidth: 300, naturalHeight: 300};
  const player = {querySelector: selector => ({textContent: selector.includes('context-item-info-title') ? 'Current song' : 'Current artist'})};
  env.document.querySelector = selector => selector.includes('floating-now-playing-bar')
    ? (selector.includes(' img') ? cover : player) : null;
  api.snapshot();
  const overlay = {hidden: true, src: ''};
  env.document.createElement = () => overlay;
  api.pip(true);
  env.document.querySelector = () => null;
  env.document.title = 'Spotify Home';
  const state = api.snapshot();
  assert.equal(state.title, 'Current song');
  assert.equal(state.artist, 'Current artist');
  assert.equal(state.artwork, 'https://i.scdn.co/image/current');
  assert.equal(state.pip, true);
  assert.equal(state.aspectRatio, 1);
  assert.equal(overlay.hidden, false);
  assert.equal(overlay.src, state.artwork);
  audio.currentSrc = 'blob:spotify/different';
  const next = api.snapshot();
  assert.notEqual(next.title, 'Current song');
  assert.equal(next.artist, '');
  assert.equal(next.artwork, '');
  assert.equal(next.pip, false);
});

test('previous track is reported and dispatched only when its button is enabled', () => {
  const {api, next: previous, stats} = fixture('.ytp-prev-button');
  assert.equal(api.snapshot().previous, true);
  assert.equal(api.snapshot().next, false);
  api.command('previous');
  assert.equal(stats().nextClicks, 1);
  previous.getAttribute = name => name === 'aria-disabled' ? 'true' : null;
  assert.equal(api.snapshot().previous, false);
  api.command('previous');
  assert.equal(stats().nextClicks, 1);
});

for (const [action, selector] of [['next', '[data-testid="npv-skip-forward-button"]'],
  ['previous', '[data-testid="npv-skip-previous-button"]']]) {
  test(`Spotify exposes and dispatches ${action} only when its real player button is enabled`, () => {
    const {env, api} = spotifyFixture();
    let clicks = 0;
    const button = {disabled: false, getAttribute: () => null, click() { clicks++; }};
    env.document.querySelector = query => query === selector ? button : null;
    assert.equal(api.snapshot()[action], true);
    api.command(action);
    assert.equal(clicks, 1);
    button.disabled = true;
    assert.equal(api.snapshot()[action], false);
    api.command(action);
    assert.equal(clicks, 1);
    button.disabled = false;
    button.getAttribute = key => key === 'aria-disabled' ? 'true' : null;
    assert.equal(api.snapshot()[action], false);
    api.command(action);
    assert.equal(clicks, 1);
  });
}

test('Spotify skip still dispatches after navigation unmounts its React button', () => {
  const {env, api} = spotifyFixture();
  let dispatches = 0, visible = true;
  const button = {disabled: false, isConnected: true, getAttribute: () => null,
    __reactProps$fixture: {onClick() { dispatches++; }},
    click() { if (this.isConnected) this.__reactProps$fixture.onClick(); }};
  env.document.querySelector = selector => visible && selector === '[data-testid="npv-skip-forward-button"]' ? button : null;
  assert.equal(api.snapshot().next, true);
  visible = false; button.isConnected = false;
  assert.equal(api.snapshot().next, true);
  api.command('next');
  assert.equal(dispatches, 1);
  visible = true; button.isConnected = true; button.disabled = true;
  assert.equal(api.snapshot().next, false);
  visible = false; button.isConnected = false;
  assert.equal(api.snapshot().next, false);
  api.command('next');
  assert.equal(dispatches, 1);
});

test('Spotify does not advertise an unmounted control without a usable dispatch handler', () => {
  const {env, api} = spotifyFixture();
  let visible = true;
  const button = {disabled: false, getAttribute: () => null, click() {}};
  env.document.querySelector = selector => visible && selector === '[data-testid="npv-skip-forward-button"]' ? button : null;
  assert.equal(api.snapshot().next, true);
  visible = false;
  assert.equal(api.snapshot().next, false);
});

test('Spotify updates artwork and notification metadata after skipping with now playing unmounted', async () => {
  const current = {track_window: {current_track: {name: 'Original song',
    artists: [{name: 'Original artist'}], album: {images: [{url: 'https://i.scdn.co/image/original', width: 300, height: 300}]}}}, disallows: {}};
  const store = {getState: () => ({playback: {current}}), dispatch() {}};
  const node = {__reactFiber$fixture: {return: {memoizedProps: {value: {store}}}}};
  const {env, api} = spotifyFixture(env => {
    env.document.querySelectorAll = selector => selector === '[data-testid]' ? [node] : [];
  });
  const audio = new env.HTMLMediaElement();
  audio.currentSrc = 'blob:spotify/original'; await audio.play();
  let visible = true, dispatches = 0;
  const button = {disabled: false, getAttribute: () => null, __reactProps$fixture: {onClick() {
    dispatches++;
    current.track_window.current_track = {name: 'Next song', artists: [{name: 'Next artist'}],
      album: {images: [{url: 'https://i.scdn.co/image/next', width: 640, height: 640}]}};
    audio.currentSrc = 'blob:spotify/next';
  }}};
  env.document.querySelector = selector => visible && selector === '[data-testid="npv-skip-forward-button"]' ? button : null;
  assert.equal(api.snapshot().title, 'Original song');
  const overlay = {src: '', hidden: true}; env.document.createElement = () => overlay;
  api.pip(true);
  visible = false;
  api.command('next');
  const state = api.snapshot();
  assert.equal(dispatches, 1);
  assert.equal(state.title, 'Next song');
  assert.equal(state.artist, 'Next artist');
  assert.equal(state.artwork, 'https://i.scdn.co/image/next');
  assert.equal(state.pip, true);
  assert.equal(state.aspectRatio, 1);
  assert.equal(overlay.hidden, false);
  assert.equal(overlay.src, state.artwork);
  current.disallows.skipping_next = true;
  assert.equal(api.snapshot().next, false);
  api.command('next');
  assert.equal(dispatches, 1);
});

test('screen off leaves fullscreen and resumes the previously playing video', async () => {
  const {env, video, api, stats} = fixture();
  env.document.fullscreenElement = video;
  env.document.exitFullscreen = async () => {
    env.document.fullscreenElement = null;
    video.paused = true;
  };

  await api.screenOff(true);

  assert.equal(env.document.fullscreenElement, null);
  assert.equal(video.paused, false);
  assert.equal(stats().plays, 1);
});

test('screen off respects a paused video and a pause during fullscreen exit', async () => {
  const {env, video, api, stats} = fixture();
  env.document.fullscreenElement = video;
  video.paused = true;
  env.document.exitFullscreen = async () => { env.document.fullscreenElement = null; };
  await api.screenOff(false);
  assert.equal(video.paused, true);

  env.document.fullscreenElement = video;
  const transition = api.screenOff(true);
  api.command('pause');
  await transition;
  assert.equal(video.paused, true);
  assert.equal(stats().plays, 0);

  api.command('play');
  assert.equal(video.paused, false);
});

test('play from media controls waits for the fullscreen exit', async () => {
  const {env, video, api, stats} = fixture();
  env.document.fullscreenElement = video;
  video.paused = true;
  let finishExit;
  env.document.exitFullscreen = () => new Promise(resolve => {
    finishExit = () => {
      env.document.fullscreenElement = null;
      resolve();
    };
  });

  const transition = api.screenOff(false);
  api.command('play');
  assert.equal(stats().plays, 0);
  finishExit();
  await transition;

  assert.equal(video.paused, false);
  assert.equal(stats().plays, 1);
});
