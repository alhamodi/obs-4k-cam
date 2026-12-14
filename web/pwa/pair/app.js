(() => {
  const qs = new URLSearchParams(location.search);
  const pathParts = location.pathname.split('/').filter(Boolean);
  let token = qs.get('token') || '';
  if (!token) {
    const pairIdx = pathParts.indexOf('pair');
    if (pairIdx >= 0 && pathParts[pairIdx + 1]) token = pathParts[pairIdx + 1];
  }
  const customSignalOrigin = qs.get('signal') ? qs.get('signal').replace(/\/+$/, '') : '';
  const apiOrigin = customSignalOrigin || location.origin;
  const wsProto = apiOrigin.startsWith('https://') ? 'wss://' : 'ws://';
  const wsOrigin = wsProto + apiOrigin.replace(/^https?:\/\//, '');

  const localVideo = document.getElementById('localVideo');
  const overlay = document.getElementById('permissionOverlay');
  const startBtn = document.getElementById('startBtn');
  const switchCamBtn = document.getElementById('switchCamBtn');
  const muteBtn = document.getElementById('muteBtn');
  const torchBtn = document.getElementById('torchBtn');
  const resSelect = document.getElementById('resSelect');
  const fpsSelect = document.getElementById('fpsSelect');
  const micSelect = document.getElementById('micSelect');
  const statusPill = document.getElementById('statusPill');
  const previewBox = document.getElementById('previewBox');
  const telemetryText = document.getElementById('telemetryText');
  const ttlText = document.getElementById('ttlText');
  const studioNameText = document.getElementById('studioNameText');
  const camMetaText = document.getElementById('camMetaText');
  const promptTitle = document.getElementById('promptTitle');
  const promptDesc = document.getElementById('promptDesc');
  const netBadge = document.getElementById('netBadge');
  const nativeAppBtn = document.getElementById('nativeAppBtn');
  const langToggleBtn = document.getElementById('langToggleBtn');

  let ar = true;
  let pairInfo = null;
  let stream = null;
  let ws = null;
  let facingMode = 'environment';
  let isMuted = false;
  let torchOn = false;
  let userStopped = false;
  let statsTimer = null;
  let ttlTimer = null;
  const peers = new Map(); // peerId -> RTCPeerConnection
  const prevBytesSent = new Map();
  const deviceId = (() => {
    const key = 'obs4k_web_dev_id';
    let id = localStorage.getItem(key);
    if (!id) {
      id = 'web-' + Math.random().toString(36).slice(2, 10);
      localStorage.setItem(key, id);
    }
    return id;
  })();

  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('../sw.js').catch(() => {});
  }

  function setStatus(label, cls = '') {
    statusPill.textContent = label;
    statusPill.className = 'pill ' + cls;
  }

  function applyLang() {
    document.documentElement.lang = ar ? 'ar' : 'en';
    document.documentElement.dir = ar ? 'rtl' : 'ltr';
    langToggleBtn.textContent = ar ? 'EN' : 'عربي';
    switchCamBtn.textContent = ar ? 'تبديل الكاميرا' : 'Switch Cam';
    muteBtn.textContent = isMuted ? (ar ? 'إلغاء الكتم' : 'Unmute') : (ar ? 'كتم الصوت' : 'Mute');
    torchBtn.textContent = torchOn ? (ar ? 'إطفاء الفلاش' : 'Torch OFF') : (ar ? 'فلاش' : 'Torch');
    startBtn.textContent = stream ? (ar ? 'STOP CAMERA' : 'STOP CAMERA') : (ar ? 'START CAMERA' : 'START CAMERA');
    if (pairInfo) {
      camMetaText.textContent = `CAM ${pairInfo.slotNumber} (${pairInfo.cameraName}) • ${ar ? 'اتصال فوري' : 'Instant WebRTC'}`;
    }
  }
  langToggleBtn.addEventListener('click', () => { ar = !ar; applyLang(); });

  async function initPairing() {
    netBadge.textContent = location.protocol === 'https:'
      ? (ar ? 'اتصال مشفّر HTTPS' : 'HTTPS Secure Context')
      : (ar ? 'تنبيه: يتطلب HTTPS على الهواتف' : 'Warning: Phones require HTTPS');
    if (location.protocol !== 'https:' && location.hostname !== 'localhost' && location.hostname !== '127.0.0.1') {
      netBadge.className = 'pill warn';
    }

    if (!token) {
      promptTitle.textContent = ar ? 'رمز الجلسة مفقود' : 'Missing Session Token';
      promptDesc.textContent = ar ? 'امسح رمز QR الصادر من برنامج الماك للبدء.' : 'Scan the QR code displayed in Mac Studio.';
      setStatus('NO TOKEN', 'warn');
      return;
    }

    try {
      const resp = await fetch(`${apiOrigin}/api/pair-info/${encodeURIComponent(token)}`);
      const data = await resp.json();
      if (!resp.ok) {
        promptTitle.textContent = ar ? 'انتهت صلاحية الرمز أو تم إبطاله' : 'Pairing Token Expired or Revoked';
        promptDesc.textContent = data.error || 'Please generate a new QR code on Mac.';
        setStatus('EXPIRED', 'warn');
        return;
      }
      pairInfo = data;
      studioNameText.textContent = pairInfo.studioName || 'OBS 4K Cam Studio';
      camMetaText.textContent = `CAM ${pairInfo.slotNumber} (${pairInfo.cameraName})`;
      if (pairInfo.srtDeepLink) {
        nativeAppBtn.href = pairInfo.srtDeepLink;
        nativeAppBtn.classList.remove('hidden');
      }
      startBtn.disabled = false;
      setStatus('READY', 'ok');
      startTtlCountdown(new Date(pairInfo.expiresAt).getTime());
    } catch (e) {
      promptTitle.textContent = ar ? 'تعذر الوصول إلى استوديو الماك' : 'Cannot Reach Mac Studio';
      promptDesc.textContent = ar ? 'تحقق من اتصال الإنترنت أو الشبكة ثم أعد المحاولة.' : e.message;
      setStatus('OFFLINE', 'warn');
    }
  }

  function startTtlCountdown(expiresMs) {
    clearInterval(ttlTimer);
    ttlTimer = setInterval(() => {
      const rem = Math.max(0, Math.floor((expiresMs - Date.now()) / 1000));
      const m = String(Math.floor(rem / 60)).padStart(2, '0');
      const s = String(rem % 60).padStart(2, '0');
      ttlText.textContent = `TTL: ${m}:${s}`;
      if (rem === 0 && !stream) {
        startBtn.disabled = true;
        setStatus('EXPIRED', 'warn');
        clearInterval(ttlTimer);
      }
    }, 1000);
  }

  async function acquireMedia() {
    const [w, h] = resSelect.value.split('x').map(Number);
    const fps = Number(fpsSelect.value) || 30;
    const micId = micSelect.value;

    const constraints = {
      video: {
        facingMode: { ideal: facingMode },
        width: { ideal: w },
        height: { ideal: h },
        frameRate: { ideal: fps, max: fps }
      },
      audio: micId ? { deviceId: { exact: micId }, echoCancellation: false, noiseSuppression: false } : true
    };

    if (stream) {
      stream.getTracks().forEach((t) => t.stop());
    }
    stream = await navigator.mediaDevices.getUserMedia(constraints);
    localVideo.srcObject = stream;
    overlay.classList.add('hidden');
    await populateMicrophones();
    checkTorchSupport();
    applyAudioMute();
  }

  async function populateMicrophones() {
    const devices = await navigator.mediaDevices.enumerateDevices();
    const mics = devices.filter((d) => d.kind === 'audioinput');
    const prev = micSelect.value;
    micSelect.innerHTML = '';
    mics.forEach((m, i) => {
      const opt = document.createElement('option');
      opt.value = m.deviceId;
      opt.textContent = m.label || `Microphone ${i + 1}`;
      micSelect.appendChild(opt);
    });
    if (prev) micSelect.value = prev;
  }

  function checkTorchSupport() {
    const vTrack = stream?.getVideoTracks()[0];
    const caps = vTrack && typeof vTrack.getCapabilities === 'function' ? vTrack.getCapabilities() : {};
    if (caps.torch) {
      torchBtn.classList.remove('hidden');
    } else {
      torchBtn.classList.add('hidden');
      torchOn = false;
    }
  }

  function applyAudioMute() {
    stream?.getAudioTracks().forEach((t) => { t.enabled = !isMuted; });
    applyLang();
  }

  function connectSignaling() {
    const devName = navigator.platform || (/iPhone|iPad/.test(navigator.userAgent) ? 'iPhone Web' : 'Android Web');
    const wsUrl = `${wsOrigin}/ws/signal?token=${encodeURIComponent(token)}&role=phone&deviceId=${encodeURIComponent(deviceId)}&deviceName=${encodeURIComponent(devName)}`;
    ws = new WebSocket(wsUrl);

    ws.onopen = () => {
      setStatus('SIGNALING', 'ok');
    };

    ws.onmessage = async (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.type === 'peer-joined' && msg.peerId) {
        await createOfferForPeer(msg.peerId);
      } else if (msg.type === 'answer' && msg.fromPeerId) {
        const pc = peers.get(msg.fromPeerId);
        if (pc) await pc.setRemoteDescription(new RTCSessionDescription(msg.sdp));
      } else if (msg.type === 'ice-candidate' && msg.fromPeerId && msg.candidate) {
        const pc = peers.get(msg.fromPeerId);
        if (pc) await pc.addIceCandidate(new RTCIceCandidate(msg.candidate)).catch(() => {});
      } else if (msg.type === 'peer-left' && msg.peerId) {
        closePeer(msg.peerId);
      } else if (msg.type === 'session-revoked') {
        stopEverything(ar ? 'تم إيقاف الجلسة من الماك' : 'Revoked by Studio');
      }
    };

    ws.onclose = (ev) => {
      if (ev.code === 4003 || ev.code === 4009) {
        stopEverything(ev.reason || 'Closed by Studio');
        return;
      }
      if (!userStopped && stream) {
        setStatus('RECONNECTING', 'warn');
        setTimeout(() => { if (!userStopped && stream) connectSignaling(); }, 2000);
      }
    };
  }

  async function createOfferForPeer(peerId) {
    closePeer(peerId);
    const pc = new RTCPeerConnection({ iceServers: pairInfo?.iceServers || [{ urls: 'stun:stun.l.google.com:19302' }] });
    peers.set(peerId, pc);
    stream.getTracks().forEach((track) => pc.addTrack(track, stream));

    pc.onicecandidate = (e) => {
      if (e.candidate && ws?.readyState === WebSocket.OPEN) {
        ws.send(JSON.stringify({ type: 'ice-candidate', toPeerId: peerId, candidate: e.candidate }));
      }
    };

    pc.onconnectionstatechange = () => {
      const states = Array.from(peers.values()).map((p) => p.connectionState);
      if (states.includes('connected')) {
        setStatus('LIVE', 'live');
        previewBox.classList.add('onair');
        if (ws?.readyState === WebSocket.OPEN) {
          ws.send(JSON.stringify({ type: 'live-state', state: 'live' }));
        }
      } else if (states.includes('failed') || states.includes('disconnected')) {
        setStatus('RECONNECTING', 'warn');
        previewBox.classList.remove('onair');
      }
    };

    const offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    if (ws?.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify({ type: 'offer', toPeerId: peerId, sdp: pc.localDescription }));
    }
  }

  function closePeer(peerId) {
    const pc = peers.get(peerId);
    if (pc) {
      pc.close();
      peers.delete(peerId);
    }
    prevBytesSent.delete(peerId);
  }

  function startStatsMonitor() {
    clearInterval(statsTimer);
    statsTimer = setInterval(async () => {
      const vTrack = stream?.getVideoTracks()[0];
      const settings = vTrack ? vTrack.getSettings() : {};
      let kbps = 0;
      let rttMs = 0;
      let loss = 0;

      const firstEntry = peers.entries().next();
      if (!firstEntry.done) {
        const [pid, pc] = firstEntry.value;
        const report = await pc.getStats().catch(() => null);
        if (report) {
          report.forEach((stat) => {
            if (stat.type === 'outbound-rtp' && stat.kind === 'video') {
              const prev = prevBytesSent.get(pid) || stat.bytesSent || 0;
              kbps = Math.max(0, Math.round(((stat.bytesSent - prev) * 8) / 1000));
              prevBytesSent.set(pid, stat.bytesSent || 0);
            }
            if (stat.type === 'candidate-pair' && stat.state === 'succeeded' && stat.currentRoundTripTime) {
              rttMs = Math.round(stat.currentRoundTripTime * 1000);
            }
            if (stat.type === 'remote-inbound-rtp' && typeof stat.packetsLost === 'number') {
              loss = Math.max(0, stat.packetsLost);
            }
          });
        }
      }
      telemetryText.textContent = `${settings.width || 0}x${settings.height || 0} • ${Math.round(settings.frameRate || 0)}fps • ${kbps} kbps • RTT ${rttMs}ms • Loss ${loss}`;
    }, 1000);
  }

  function stopEverything(reason) {
    userStopped = true;
    clearInterval(statsTimer);
    for (const pid of Array.from(peers.keys())) closePeer(pid);
    if (ws) { ws.close(); ws = null; }
    if (stream) { stream.getTracks().forEach((t) => t.stop()); stream = null; }
    localVideo.srcObject = null;
    overlay.classList.remove('hidden');
    previewBox.classList.remove('onair');
    switchCamBtn.disabled = true;
    muteBtn.disabled = true;
    torchBtn.classList.add('hidden');
    startBtn.classList.remove('stop');
    setStatus(reason ? 'STOPPED' : 'IDLE', reason ? 'warn' : 'ok');
    if (reason) promptDesc.textContent = reason;
    applyLang();
  }

  startBtn.addEventListener('click', async () => {
    if (stream) {
      stopEverything();
      return;
    }
    try {
      userStopped = false;
      startBtn.disabled = true;
      await acquireMedia();
      switchCamBtn.disabled = false;
      muteBtn.disabled = false;
      startBtn.classList.add('stop');
      startBtn.disabled = false;
      applyLang();
      connectSignaling();
      startStatsMonitor();
    } catch (e) {
      startBtn.disabled = false;
      promptTitle.textContent = ar ? 'تم رفض أو تعذر تشغيل الكاميرا' : 'Camera Permission Denied or Unavailable';
      promptDesc.textContent = e.message;
      setStatus('ERROR', 'warn');
    }
  });

  switchCamBtn.addEventListener('click', async () => {
    if (!stream) return;
    facingMode = facingMode === 'environment' ? 'user' : 'environment';
    await acquireMedia();
    for (const pc of peers.values()) {
      const vTrack = stream.getVideoTracks()[0];
      const sender = pc.getSenders().find((s) => s.track?.kind === 'video');
      if (sender && vTrack) await sender.replaceTrack(vTrack);
    }
  });

  muteBtn.addEventListener('click', () => {
    isMuted = !isMuted;
    applyAudioMute();
  });

  torchBtn.addEventListener('click', async () => {
    const vTrack = stream?.getVideoTracks()[0];
    if (!vTrack) return;
    torchOn = !torchOn;
    await vTrack.applyConstraints({ advanced: [{ torch: torchOn }] }).catch(() => { torchOn = false; });
    applyLang();
  });

  async function replaceTracksOnChange() {
    if (!stream) return;
    await acquireMedia();
    const vTrack = stream.getVideoTracks()[0];
    const aTrack = stream.getAudioTracks()[0];
    for (const pc of peers.values()) {
      for (const s of pc.getSenders()) {
        if (s.track?.kind === 'video' && vTrack) await s.replaceTrack(vTrack);
        if (s.track?.kind === 'audio' && aTrack) await s.replaceTrack(aTrack);
      }
    }
  }

  resSelect.addEventListener('change', replaceTracksOnChange);
  fpsSelect.addEventListener('change', replaceTracksOnChange);
  micSelect.addEventListener('change', replaceTracksOnChange);

  initPairing();
})();
