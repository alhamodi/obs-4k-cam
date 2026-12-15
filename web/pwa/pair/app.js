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
  const actualBadge = document.getElementById('actualBadge');
  const startBtn = document.getElementById('startBtn');
  const switchCamBtn = document.getElementById('switchCamBtn');
  const muteBtn = document.getElementById('muteBtn');
  const torchBtn = document.getElementById('torchBtn');
  const resSelect = document.getElementById('resSelect');
  const fpsSelect = document.getElementById('fpsSelect');
  const micSelect = document.getElementById('micSelect');
  const gainSlider = document.getElementById('gainSlider');
  const gainLabel = document.getElementById('gainLabel');
  const audioMeterFill = document.getElementById('audioMeterFill');
  const statusPill = document.getElementById('statusPill');
  const qualityPill = document.getElementById('qualityPill');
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
  let rawStream = null;
  let txStream = null;
  let audioCtx = null;
  let gainNode = null;
  let analyserNode = null;
  let wakeLock = null;
  let ws = null;
  let facingMode = 'environment';
  let isMuted = false;
  let torchOn = false;
  let userStopped = false;
  let reconnectAttempt = 0;
  let reconnectTimer = null;
  let wsPingTimer = null;
  let statsTimer = null;
  let meterTimer = null;
  let ttlTimer = null;
  let mediaConfirmed = false;
  const peers = new Map();
  const prevBytesSent = new Map();
  const deviceId = (() => {
    const key = 'obs4k_web_dev_id';
    let id = localStorage.getItem(key);
    if (!id) {
      if (window.crypto && typeof window.crypto.getRandomValues === 'function') {
        const bytes = new Uint8Array(12);
        window.crypto.getRandomValues(bytes);
        id = 'web-' + Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
      } else {
        id = 'web-' + Math.random().toString(36).slice(2, 12);
      }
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

  function setQuality(label, cls = 'ok') {
    qualityPill.textContent = label;
    qualityPill.className = 'pill ' + cls;
    qualityPill.classList.remove('hidden');
  }

  function applyLang() {
    document.documentElement.lang = ar ? 'ar' : 'en';
    document.documentElement.dir = ar ? 'rtl' : 'ltr';
    langToggleBtn.textContent = ar ? 'EN' : 'عربي';
    switchCamBtn.textContent = ar ? 'تبديل الكاميرا' : 'Switch Cam';
    muteBtn.textContent = isMuted ? (ar ? 'إلغاء الكتم' : 'Unmute') : (ar ? 'كتم' : 'Mute');
    torchBtn.textContent = torchOn ? (ar ? 'إطفاء الفلاش' : 'Torch OFF') : (ar ? 'فلاش' : 'Torch');
    startBtn.textContent = rawStream ? 'STOP CAMERA' : 'START CAMERA';
    gainLabel.textContent = `${ar ? 'الصوت' : 'Gain'} ${gainSlider.value}%`;
    if (pairInfo) {
      camMetaText.textContent = `CAM ${pairInfo.slotNumber} (${pairInfo.cameraName}) • ${ar ? 'بدون تثبيت WebRTC' : 'Zero-Install WebRTC'}`;
    }
  }
  langToggleBtn.addEventListener('click', () => { ar = !ar; applyLang(); });

  async function acquireWakeLock() {
    try {
      if ('wakeLock' in navigator && !wakeLock) {
        wakeLock = await navigator.wakeLock.request('screen');
        wakeLock.addEventListener('release', () => { wakeLock = null; });
      }
    } catch {}
  }

  function releaseWakeLock() {
    try {
      if (wakeLock) {
        wakeLock.release().catch(() => {});
        wakeLock = null;
      }
    } catch {}
  }

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible' && rawStream && !userStopped) {
      acquireWakeLock();
    }
  });

  async function initPairing() {
    const isSecure = location.protocol === 'https:' || location.hostname === 'localhost' || location.hostname === '127.0.0.1';
    netBadge.textContent = isSecure
      ? (ar ? 'اتصال آمن HTTPS' : 'Secure HTTPS Ready')
      : (ar ? 'تنبيه: يتطلب المتصفح HTTPS لفتح الكاميرا' : 'Warning: Phones require HTTPS for Camera');
    netBadge.className = isSecure ? 'pill ok' : 'pill warn';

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
      promptDesc.textContent = ar ? 'تحقق من الشبكة أو خادم الإشارات ثم أعد المحاولة.' : e.message;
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
      if (rem === 0 && !rawStream) {
        startBtn.disabled = true;
        setStatus('EXPIRED', 'warn');
        clearInterval(ttlTimer);
      }
    }, 1000);
  }

  function buildAudioPipeline(inputStream) {
    const audioTracks = inputStream.getAudioTracks();
    const out = new MediaStream();
    inputStream.getVideoTracks().forEach((t) => out.addTrack(t));
    if (!audioTracks.length) return out;

    try {
      const AC = window.AudioContext || window.webkitAudioContext;
      if (AC) {
        if (!audioCtx || audioCtx.state === 'closed') audioCtx = new AC();
        if (audioCtx.state === 'suspended') audioCtx.resume().catch(() => {});
        const src = audioCtx.createMediaStreamSource(new MediaStream([audioTracks[0]]));
        gainNode = audioCtx.createGain();
        gainNode.gain.value = isMuted ? 0 : (Number(gainSlider.value) / 100);
        analyserNode = audioCtx.createAnalyser();
        analyserNode.fftSize = 256;
        const dest = audioCtx.createMediaStreamDestination();
        src.connect(gainNode);
        gainNode.connect(analyserNode);
        gainNode.connect(dest);
        dest.stream.getAudioTracks().forEach((t) => out.addTrack(t));
        startAudioMeter();
        return out;
      }
    } catch {}
    audioTracks.forEach((t) => { t.enabled = !isMuted; out.addTrack(t); });
    return out;
  }

  function startAudioMeter() {
    clearInterval(meterTimer);
    meterTimer = setInterval(() => {
      if (!analyserNode || isMuted) {
        audioMeterFill.style.width = '0%';
        return;
      }
      const data = new Uint8Array(analyserNode.frequencyBinCount);
      analyserNode.getByteTimeDomainData(data);
      let peak = 0;
      for (let i = 0; i < data.length; i++) {
        const v = Math.abs((data[i] - 128) / 128);
        if (v > peak) peak = v;
      }
      audioMeterFill.style.width = `${Math.min(100, Math.round(peak * 180))}%`;
    }, 85);
  }

  function applyAudioGainAndMute() {
    if (gainNode) {
      gainNode.gain.value = isMuted ? 0 : (Number(gainSlider.value) / 100);
    }
    rawStream?.getAudioTracks().forEach((t) => { t.enabled = !isMuted; });
    txStream?.getAudioTracks().forEach((t) => { t.enabled = !isMuted; });
    applyLang();
  }

  async function tryGetUserMediaWithFallback(reqW, reqH, reqFps, micId) {
    const tiers = [
      [reqW, reqH, reqFps],
      [1920, 1080, Math.min(30, reqFps)],
      [1280, 720, 30],
    ];
    let lastErr = null;
    for (const [w, h, fps] of tiers) {
      if (w > reqW) continue;
      try {
        return await navigator.mediaDevices.getUserMedia({
          video: {
            facingMode: { ideal: facingMode },
            width: { ideal: w },
            height: { ideal: h },
            frameRate: { ideal: fps, max: fps }
          },
          audio: micId ? { deviceId: { exact: micId }, echoCancellation: false, noiseSuppression: false } : true
        });
      } catch (e) {
        lastErr = e;
        if (e.name === 'NotAllowedError' || e.name === 'SecurityError') throw e;
      }
    }
    // Video-only fallback if microphone denied/missing
    try {
      return await navigator.mediaDevices.getUserMedia({
        video: { facingMode: { ideal: facingMode }, width: { ideal: 1280 }, height: { ideal: 720 } },
        audio: false
      });
    } catch {
      throw lastErr;
    }
  }

  async function acquireMedia() {
    const [reqW, reqH] = resSelect.value.split('x').map(Number);
    const reqFps = Number(fpsSelect.value) || 30;
    const micId = micSelect.value;

    if (rawStream) rawStream.getTracks().forEach((t) => t.stop());
    rawStream = await tryGetUserMediaWithFallback(reqW, reqH, reqFps, micId);
    txStream = buildAudioPipeline(rawStream);
    localVideo.srcObject = rawStream;
    overlay.classList.add('hidden');
    updateActualResolutionBadge(reqW, reqH);
    await populateMicrophones();
    checkTorchSupport();
    applyAudioGainAndMute();
    await acquireWakeLock();
  }

  function updateActualResolutionBadge(reqW, reqH) {
    const vTrack = rawStream?.getVideoTracks()[0];
    if (!vTrack) return;
    const s = vTrack.getSettings();
    const aw = s.width || 0;
    const ah = s.height || 0;
    const afps = Math.round(s.frameRate || 0);
    actualBadge.classList.remove('hidden');
    const downgraded = (reqW >= 3840 && Math.max(aw, ah) < 3000) || (reqW >= 1920 && Math.max(aw, ah) < 1600);
    if (downgraded) {
      actualBadge.classList.add('downgrade');
      actualBadge.textContent = `${aw}x${ah}@${afps} (Downgraded)`;
    } else {
      actualBadge.classList.remove('downgrade');
      actualBadge.textContent = `ACTUAL ${aw}x${ah} @ ${afps}fps`;
    }
  }

  async function populateMicrophones() {
    const devices = await navigator.mediaDevices.enumerateDevices().catch(() => []);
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
    const vTrack = rawStream?.getVideoTracks()[0];
    const caps = vTrack && typeof vTrack.getCapabilities === 'function' ? vTrack.getCapabilities() : {};
    if (caps.torch) {
      torchBtn.classList.remove('hidden');
    } else {
      torchBtn.classList.add('hidden');
      torchOn = false;
    }
  }

  async function fetchIceServers() {
    try {
      const r = await fetch(`${apiOrigin}/api/ice-config?token=${encodeURIComponent(token)}`);
      if (r.ok) {
        const d = await r.json();
        if (Array.isArray(d.iceServers) && d.iceServers.length) return d.iceServers;
      }
    } catch {}
    return pairInfo?.iceServers || [{ urls: 'stun:stun.l.google.com:19302' }];
  }

  function scheduleReconnect() {
    if (userStopped || !rawStream || reconnectTimer) return;
    const waitMs = Math.min(10000, Math.round(1500 * Math.pow(1.6, reconnectAttempt)));
    reconnectAttempt += 1;
    setStatus(`RETRY ${Math.round(waitMs / 1000)}s`, 'warn');
    reconnectTimer = setTimeout(() => {
      reconnectTimer = null;
      if (!userStopped && rawStream) connectSignaling();
    }, waitMs);
  }

  function connectSignaling() {
    const devName = /iPhone|iPad/.test(navigator.userAgent)
      ? 'iPhone'
      : (/Android/.test(navigator.userAgent) ? 'Android' : 'Wireless Camera');
    const wsUrl = `${wsOrigin}/ws/signal?token=${encodeURIComponent(token)}&role=phone&deviceId=${encodeURIComponent(deviceId)}&deviceName=${encodeURIComponent(devName)}`;
    if (ws && ws.readyState <= 1) ws.close();
    ws = new WebSocket(wsUrl);

    ws.onopen = () => {
      reconnectAttempt = 0;
      clearInterval(wsPingTimer);
      wsPingTimer = setInterval(() => {
        if (ws?.readyState === WebSocket.OPEN) {
          ws.send(JSON.stringify({ type: 'ping', ts: Date.now() }));
        }
      }, 15000);
      setStatus('SIGNALING', 'ok');
    };

    ws.onmessage = async (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.type === 'pong') return;
      if (msg.type === 'peer-joined' && msg.peerId) {
        const cur = peers.get(msg.peerId);
        if (cur && (cur.connectionState === 'connected' || cur.connectionState === 'connecting' || cur.iceConnectionState === 'connected')) {
          return;
        }
        await createOfferForPeer(msg.peerId, msg.iceServers);
      } else if (msg.type === 'answer' && msg.fromPeerId) {
        const pc = peers.get(msg.fromPeerId);
        if (pc) await pc.setRemoteDescription(new RTCSessionDescription(msg.sdp));
      } else if (msg.type === 'ice-candidate' && msg.fromPeerId && msg.candidate) {
        const pc = peers.get(msg.fromPeerId);
        if (pc) await pc.addIceCandidate(new RTCIceCandidate(msg.candidate)).catch(() => {});
      } else if (msg.type === 'peer-left' && msg.peerId) {
        closePeer(msg.peerId);
      } else if (msg.type === 'session-revoked') {
        stopEverything(ar ? 'تم إيقاف الجلسة من الماك' : 'Session revoked by studio');
      }
    };

    ws.onclose = (ev) => {
      clearInterval(wsPingTimer);
      wsPingTimer = null;
      if (ev.code === 4003 || ev.code === 4009) {
        stopEverything(ev.reason || 'Session closed by studio');
        return;
      }
      scheduleReconnect();
    };
  }

  function applySenderTuning(pc, peerId) {
    try {
      const [reqW] = resSelect.value.split('x').map(Number);
      const isWallPreview = peerId.startsWith('wall-');
      const targetObsBitrate = reqW >= 3840 ? 8_000_000 : (reqW >= 1920 ? 4_500_000 : 2_500_000);

      for (const t of pc.getTransceivers()) {
        if (t.sender?.track?.kind === 'video' && typeof t.setCodecPreferences === 'function' && RTCRtpReceiver.getCapabilities) {
          const caps = RTCRtpReceiver.getCapabilities('video')?.codecs || [];
          const h264 = caps.filter((c) => (c.mimeType || '').toLowerCase() === 'video/h264');
          const rest = caps.filter((c) => (c.mimeType || '').toLowerCase() !== 'video/h264');
          if (h264.length) t.setCodecPreferences([...h264, ...rest]);
        }
      }

      for (const sender of pc.getSenders()) {
        if (sender.track?.kind !== 'video' || typeof sender.getParameters !== 'function') continue;
        const params = sender.getParameters() || {};
        if (!params.encodings || !params.encodings.length) params.encodings = [{}];
        if (isWallPreview) {
          params.encodings[0].scaleResolutionDownBy = 2.5;
          params.encodings[0].maxBitrate = 800_000;
          params.encodings[0].maxFramerate = 15;
          params.degradationPreference = 'maintain-framerate';
        } else {
          params.encodings[0].scaleResolutionDownBy = 1.0;
          params.encodings[0].maxBitrate = targetObsBitrate;
          params.degradationPreference = 'maintain-framerate';
        }
        sender.setParameters(params).catch(() => {});
      }
    } catch {}
  }

  async function createOfferForPeer(peerId, inlineIce) {
    closePeer(peerId);
    const iceServers = inlineIce || await fetchIceServers();
    const pc = new RTCPeerConnection({ iceServers });
    peers.set(peerId, pc);
    const activeStream = txStream || rawStream;
    activeStream.getTracks().forEach((track) => {
      if (track.kind === 'video') track.contentHint = 'motion';
      pc.addTrack(track, activeStream);
    });
    applySenderTuning(pc, peerId);

    pc.onicecandidate = (e) => {
      if (e.candidate && ws?.readyState === WebSocket.OPEN) {
        ws.send(JSON.stringify({ type: 'ice-candidate', toPeerId: peerId, candidate: e.candidate }));
      }
    };

    const updateConnStatus = async () => {
      const states = Array.from(peers.values()).map((p) => p.connectionState);
      const iceStates = Array.from(peers.values()).map((p) => p.iceConnectionState);
      if (states.includes('connected') || iceStates.includes('connected') || iceStates.includes('completed')) {
        if (mediaConfirmed) {
          setStatus('LIVE', 'live');
          previewBox.classList.add('onair');
          if (ws?.readyState === WebSocket.OPEN) {
            ws.send(JSON.stringify({ type: 'live-state', state: 'live' }));
          }
        } else {
          setStatus('CONNECTED', 'ok');
        }
      } else if (states.includes('failed') || iceStates.includes('failed')) {
        mediaConfirmed = false;
        setStatus('RECONNECTING', 'warn');
        setQuality('POOR', 'warn');
        previewBox.classList.remove('onair');
        if (ws?.readyState === WebSocket.OPEN) {
          try {
            const restartOffer = await pc.createOffer({ iceRestart: true });
            await pc.setLocalDescription(restartOffer);
            ws.send(JSON.stringify({ type: 'offer', toPeerId: peerId, sdp: pc.localDescription }));
          } catch {}
        }
      } else if (states.includes('disconnected') || iceStates.includes('disconnected')) {
        setStatus('RECONNECTING', 'warn');
        setQuality('POOR', 'warn');
        previewBox.classList.remove('onair');
      }
    };

    pc.onconnectionstatechange = updateConnStatus;
    pc.oniceconnectionstatechange = updateConnStatus;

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
      const vTrack = rawStream?.getVideoTracks()[0];
      const s = vTrack ? vTrack.getSettings() : {};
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
              if ((stat.framesEncoded || 0) > 0 && !mediaConfirmed && (pc.connectionState === 'connected' || pc.iceConnectionState === 'connected' || pc.iceConnectionState === 'completed')) {
                mediaConfirmed = true;
                setStatus('LIVE', 'live');
                previewBox.classList.add('onair');
                if (ws?.readyState === WebSocket.OPEN) {
                  ws.send(JSON.stringify({ type: 'live-state', state: 'live' }));
                }
              }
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

      if (peers.size > 0) {
        if (loss > 15 || rttMs > 250) setQuality('POOR', 'warn');
        else if (loss > 4 || rttMs > 120) setQuality('FAIR', 'warn');
        else if (rttMs > 50 || loss > 0) setQuality('GOOD', 'ok');
        else setQuality('EXCELLENT', 'ok');
      }
      telemetryText.textContent = `${s.width || 0}x${s.height || 0} • ${Math.round(s.frameRate || 0)}fps • ${kbps} kbps • RTT ${rttMs}ms • Loss ${loss}`;
    }, 1000);
  }

  function stopEverything(reason) {
    userStopped = true;
    mediaConfirmed = false;
    clearTimeout(reconnectTimer);
    reconnectTimer = null;
    clearInterval(wsPingTimer);
    wsPingTimer = null;
    clearInterval(statsTimer);
    clearInterval(meterTimer);
    releaseWakeLock();
    for (const pid of Array.from(peers.keys())) closePeer(pid);
    if (ws) { ws.close(); ws = null; }
    if (rawStream) { rawStream.getTracks().forEach((t) => t.stop()); rawStream = null; }
    if (txStream) { txStream.getTracks().forEach((t) => t.stop()); txStream = null; }
    localVideo.srcObject = null;
    actualBadge.classList.add('hidden');
    qualityPill.classList.add('hidden');
    audioMeterFill.style.width = '0%';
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

  window.addEventListener('offline', () => {
    setStatus('NET LOST', 'warn');
    setQuality('OFFLINE', 'warn');
  });
  window.addEventListener('online', () => {
    if (rawStream && !userStopped) {
      reconnectAttempt = 0;
      connectSignaling();
    }
  });

  startBtn.addEventListener('click', async () => {
    if (rawStream) {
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
      const denied = e && (e.name === 'NotAllowedError' || e.name === 'PermissionDeniedError');
      promptTitle.textContent = denied
        ? (ar ? 'تم رفض إذن الكاميرا أو الميكروفون' : 'Camera / Microphone Permission Denied')
        : (ar ? 'تعذر فتح الكاميرا' : 'Camera Unavailable');
      promptDesc.textContent = denied
        ? (ar ? 'فعّل أذونات الكاميرا والميكروفون لهذا الموقع من إعدادات المتصفح ثم اضغط START CAMERA.' : 'Allow Camera & Microphone in your browser site settings, then tap START CAMERA.')
        : (e?.message || 'Unknown camera error');
      setStatus('ERROR', 'warn');
    }
  });

  switchCamBtn.addEventListener('click', async () => {
    if (!rawStream) return;
    facingMode = facingMode === 'environment' ? 'user' : 'environment';
    await replaceTracksOnChange();
  });

  muteBtn.addEventListener('click', () => {
    isMuted = !isMuted;
    applyAudioGainAndMute();
  });

  gainSlider.addEventListener('input', () => {
    applyAudioGainAndMute();
  });

  torchBtn.addEventListener('click', async () => {
    const vTrack = rawStream?.getVideoTracks()[0];
    if (!vTrack) return;
    torchOn = !torchOn;
    await vTrack.applyConstraints({ advanced: [{ torch: torchOn }] }).catch(() => { torchOn = false; });
    applyLang();
  });

  async function replaceTracksOnChange() {
    if (!rawStream) return;
    await acquireMedia();
    const active = txStream || rawStream;
    const vTrack = active.getVideoTracks()[0];
    const aTrack = active.getAudioTracks()[0];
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
