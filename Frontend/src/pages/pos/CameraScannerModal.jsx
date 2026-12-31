import React, { useEffect, useRef, useState, useCallback } from 'react';
import {
  X,
  Camera,
  Volume2,
  VolumeX,
  Upload,
  RotateCcw,
  CheckCircle2,
  Flashlight,
  FlashlightOff,
  Compass,
} from 'lucide-react';
import { decodeFromRgba } from '../../utils/pos/barcodeDecoderCore';

const SAME_CODE_COOLDOWN_MS = 2200;
const MISSES_BEFORE_RELEASE = 6;
const MAX_ROI_CAPTURE_SIDE = 960;
const LIVE_FRAME_BUDGET_MS = 480;
const ROI_FRACTION = 0.78; // Square ROI relative to min(videoWidth, videoHeight)

function playBeep(type = 'success') {
  try {
    const ctx = new (window.AudioContext || window.webkitAudioContext)();
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.frequency.value = type === 'success' ? 1040 : 420;
    gain.gain.value = 0.08;
    osc.start();
    osc.stop(ctx.currentTime + (type === 'success' ? 0.09 : 0.18));
  } catch {
    // Ignore audio context restrictions
  }
}

export default function CameraScannerModal({
  open,
  onClose,
  onBarcodeDetected,
  recentScans = [],
  onUndoLast,
}) {
  const videoRef = useRef(null);
  const streamRef = useRef(null);
  const trackRef = useRef(null);
  const captureCanvasRef = useRef(null);
  const workerRef = useRef(null);
  const workerBusyRef = useRef(false);
  const workerReqIdRef = useRef(0);
  const rafRef = useRef(null);
  const activeRef = useRef(false);

  // Deduplication & scan lock state
  const apiInFlightRef = useRef(false);
  const lastCodeRef = useRef('');
  const lastTimeRef = useRef(0);
  const codePresentRef = useRef(false);
  const consecutiveMissesRef = useRef(0);
  const totalMissesRef = useRef(0);
  const successTimerRef = useRef(null);

  const [devices, setDevices] = useState([]);
  const [selectedDeviceId, setSelectedDeviceId] = useState('');
  const [soundEnabled, setSoundEnabled] = useState(true);
  const [torchSupported, setTorchSupported] = useState(false);
  const [torchEnabled, setTorchEnabled] = useState(false);
  const [status, setStatus] = useState('Scan your barcode from any angle');
  const [guidance, setGuidance] = useState('');
  const [scanCount, setScanCount] = useState(0);
  const [error, setError] = useState('');
  const [lastDetection, setLastDetection] = useState(null); // { code, format, angle, elapsedMs, points, roiW, roiH, ok }
  const [successFlash, setSuccessFlash] = useState(false);

  const soundEnabledRef = useRef(soundEnabled);
  useEffect(() => {
    soundEnabledRef.current = soundEnabled;
  }, [soundEnabled]);

  const onBarcodeDetectedRef = useRef(onBarcodeDetected);
  useEffect(() => {
    onBarcodeDetectedRef.current = onBarcodeDetected;
  }, [onBarcodeDetected]);

  const stopCamera = useCallback(() => {
    activeRef.current = false;
    if (rafRef.current) {
      cancelAnimationFrame(rafRef.current);
      rafRef.current = null;
    }
    if (successTimerRef.current) {
      clearTimeout(successTimerRef.current);
      successTimerRef.current = null;
    }
    if (workerRef.current) {
      try {
        workerRef.current.terminate();
      } catch {
        // Ignore terminate errors
      }
      workerRef.current = null;
    }
    workerBusyRef.current = false;
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => {
        try {
          t.stop();
        } catch {
          // Ignore track stop errors
        }
      });
      streamRef.current = null;
    }
    trackRef.current = null;
    if (videoRef.current) {
      videoRef.current.srcObject = null;
    }
    setTorchSupported(false);
    setTorchEnabled(false);
  }, []);

  const handleDecoded = useCallback(async (detection, roiW = 0, roiH = 0, fromUpload = false) => {
    const code = String(detection?.text || '').trim();
    if (!code) return;

    const now = Date.now();
    consecutiveMissesRef.current = 0;
    totalMissesRef.current = 0;

    if (!fromUpload) {
      // Prevent duplicate additions while the same barcode remains visible or rotated
      if (
        code === lastCodeRef.current &&
        (codePresentRef.current || now - lastTimeRef.current < SAME_CODE_COOLDOWN_MS)
      ) {
        return;
      }
      if (apiInFlightRef.current) return;
    }

    lastCodeRef.current = code;
    lastTimeRef.current = now;
    codePresentRef.current = !fromUpload;
    apiInFlightRef.current = true;
    setGuidance('');
    setStatus(`Checking product (${code})...`);

    try {
      const ok = await onBarcodeDetectedRef.current?.(code);
      if (ok) {
        if (soundEnabledRef.current) playBeep('success');
        setScanCount((c) => c + 1);
        setStatus(`Added ${code}`);
        setSuccessFlash(true);
        setLastDetection({
          code,
          format: detection.format,
          angle: detection.angle,
          elapsedMs: detection.elapsedMs,
          points: detection.points || [],
          roiW,
          roiH,
          ok: true,
        });
      } else {
        if (soundEnabledRef.current) playBeep('error');
        setStatus(`Product not found for barcode: ${code}`);
        setSuccessFlash(false);
        setLastDetection({
          code,
          format: detection.format,
          angle: detection.angle,
          elapsedMs: detection.elapsedMs,
          points: detection.points || [],
          roiW,
          roiH,
          ok: false,
        });
      }
      if (successTimerRef.current) clearTimeout(successTimerRef.current);
      successTimerRef.current = setTimeout(() => {
        setSuccessFlash(false);
        setLastDetection(null);
      }, 1100);
    } finally {
      apiInFlightRef.current = false;
    }
  }, []);

  const handleMiss = useCallback((qualityHint) => {
    consecutiveMissesRef.current += 1;
    totalMissesRef.current += 1;
    // Only consider the product removed after multiple consecutive missed decodes
    // so a temporary angle failure never causes a duplicate re-add.
    if (consecutiveMissesRef.current >= MISSES_BEFORE_RELEASE) {
      codePresentRef.current = false;
    }
    if (totalMissesRef.current >= 8 && qualityHint) {
      setGuidance(qualityHint);
    }
  }, []);

  const toggleTorch = async () => {
    const track = trackRef.current;
    if (!track || !torchSupported) return;
    const next = !torchEnabled;
    try {
      await track.applyConstraints({ advanced: [{ torch: next }] });
      setTorchEnabled(next);
    } catch {
      setTorchEnabled(false);
    }
  };

  useEffect(() => {
    if (!open) {
      stopCamera();
      return undefined;
    }

    let cancelled = false;
    activeRef.current = true;
    lastCodeRef.current = '';
    lastTimeRef.current = 0;
    codePresentRef.current = false;
    consecutiveMissesRef.current = 0;
    totalMissesRef.current = 0;
    apiInFlightRef.current = false;
    setError('');
    setGuidance('');
    setLastDetection(null);
    setSuccessFlash(false);
    setStatus('Scan your barcode from any angle');

    // Create reusable offscreen capture canvas
    if (!captureCanvasRef.current) {
      captureCanvasRef.current = document.createElement('canvas');
    }

    // Initialize Web Worker for non-blocking 360-degree decoding (with main-thread fallback)
    let worker = null;
    try {
      worker = new Worker(new URL('../../utils/pos/barcodeDecoderWorker.js', import.meta.url), {
        type: 'module',
      });
      workerRef.current = worker;
    } catch {
      workerRef.current = null;
    }

    let lastRoiW = 0;
    let lastRoiH = 0;

    if (worker) {
      worker.onmessage = (event) => {
        workerBusyRef.current = false;
        if (cancelled || !activeRef.current) return;
        const { result, guidance: hint } = event.data || {};
        if (result) {
          handleDecoded(result, lastRoiW, lastRoiH, false);
        } else {
          handleMiss(hint);
        }
      };
      worker.onerror = () => {
        workerBusyRef.current = false;
      };
    }

    const decodeCurrentFrame = () => {
      if (cancelled || !activeRef.current) return;
      rafRef.current = requestAnimationFrame(decodeCurrentFrame);

      if (workerBusyRef.current || apiInFlightRef.current) return;
      const video = videoRef.current;
      if (!video || video.readyState < 2 || !video.videoWidth || !video.videoHeight) return;

      const vw = video.videoWidth;
      const vh = video.videoHeight;

      // Capture a generous square center region preserving quiet zones & diagonal corners
      const rawSide = Math.round(Math.min(vw, vh) * ROI_FRACTION);
      const sx = Math.max(0, Math.round((vw - rawSide) * 0.5));
      const sy = Math.max(0, Math.round((vh - rawSide) * 0.5));
      const scale = rawSide > MAX_ROI_CAPTURE_SIDE ? MAX_ROI_CAPTURE_SIDE / rawSide : 1;
      const dstSide = Math.max(120, Math.round(rawSide * scale));

      const canvas = captureCanvasRef.current;
      if (canvas.width !== dstSide || canvas.height !== dstSide) {
        canvas.width = dstSide;
        canvas.height = dstSide;
      }

      const ctx = canvas.getContext('2d', { willReadFrequently: true });
      if (!ctx) return;

      ctx.drawImage(video, sx, sy, rawSide, rawSide, 0, 0, dstSide, dstSide);
      const imageData = ctx.getImageData(0, 0, dstSide, dstSide);
      lastRoiW = dstSide;
      lastRoiH = dstSide;

      const opts = { maxTimeMs: LIVE_FRAME_BUDGET_MS, enablePreprocess: true, enableSweep: true };

      if (workerRef.current) {
        workerBusyRef.current = true;
        workerReqIdRef.current += 1;
        const buf = imageData.data.buffer;
        workerRef.current.postMessage(
          { id: workerReqIdRef.current, buffer: buf, width: dstSide, height: dstSide, options: opts },
          [buf]
        );
      } else {
        // Graceful fallback when Web Worker is unavailable
        const outcome = decodeFromRgba(imageData.data, dstSide, dstSide, opts);
        if (outcome.result) {
          handleDecoded(outcome.result, dstSide, dstSide, false);
        } else {
          handleMiss(outcome.guidance);
        }
      }
    };

    const startStream = async () => {
      try {
        if (!navigator.mediaDevices?.getUserMedia) {
          if (!cancelled) setError('Camera scanning is not supported in this browser.');
          return;
        }

        const videoConstraints = {
          width: { ideal: 1280 },
          height: { ideal: 720 },
        };
        if (selectedDeviceId) {
          videoConstraints.deviceId = { exact: selectedDeviceId };
        } else {
          videoConstraints.facingMode = { ideal: 'environment' };
        }

        const stream = await navigator.mediaDevices.getUserMedia({
          video: videoConstraints,
          audio: false,
        });

        if (cancelled) {
          stream.getTracks().forEach((t) => t.stop());
          return;
        }

        streamRef.current = stream;
        const track = stream.getVideoTracks()[0] || null;
        trackRef.current = track;

        // Apply continuous autofocus and inspect torch support only where hardware allows
        if (track && typeof track.getCapabilities === 'function') {
          try {
            const caps = track.getCapabilities() || {};
            if (Array.isArray(caps.focusMode) && caps.focusMode.includes('continuous')) {
              await track.applyConstraints({ advanced: [{ focusMode: 'continuous' }] }).catch(() => {});
            }
            setTorchSupported(Boolean(caps.torch));
          } catch {
            setTorchSupported(false);
          }
        }

        // Refresh camera list after permission is granted so labels populate
        try {
          const allDevices = await navigator.mediaDevices.enumerateDevices();
          const videoDevices = allDevices.filter((d) => d.kind === 'videoinput');
          if (!cancelled) setDevices(videoDevices);
        } catch {
          // Ignore enumerate errors
        }

        if (videoRef.current) {
          videoRef.current.srcObject = stream;
          await videoRef.current.play().catch(() => {});
        }

        rafRef.current = requestAnimationFrame(decodeCurrentFrame);
      } catch {
        if (!cancelled) {
          setError('Camera permission denied or camera unavailable.');
        }
      }
    };

    startStream();

    return () => {
      cancelled = true;
      stopCamera();
    };
  }, [open, selectedDeviceId, stopCamera, handleDecoded, handleMiss]);

  const handleImageUpload = async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const url = URL.createObjectURL(file);
    try {
      const img = new Image();
      img.decoding = 'sync';
      await new Promise((resolve, reject) => {
        img.onload = resolve;
        img.onerror = reject;
        img.src = url;
      });

      const maxDim = 1400;
      const scale = Math.max(img.naturalWidth, img.naturalHeight) > maxDim
        ? maxDim / Math.max(img.naturalWidth, img.naturalHeight)
        : 1;
      const w = Math.max(1, Math.round(img.naturalWidth * scale));
      const h = Math.max(1, Math.round(img.naturalHeight * scale));

      const canvas = document.createElement('canvas');
      canvas.width = w;
      canvas.height = h;
      const ctx = canvas.getContext('2d', { willReadFrequently: true });
      ctx.fillStyle = '#FFFFFF';
      ctx.fillRect(0, 0, w, h);
      ctx.drawImage(img, 0, 0, w, h);
      const imageData = ctx.getImageData(0, 0, w, h);

      setStatus('Decoding image across 360°...');
      const outcome = decodeFromRgba(imageData.data, w, h, {
        maxTimeMs: 0,
        enablePreprocess: true,
        enableSweep: true,
      });

      if (outcome.result) {
        await handleDecoded(outcome.result, w, h, true);
      } else {
        if (soundEnabledRef.current) playBeep('error');
        setStatus('Could not decode barcode from image.');
        if (outcome.guidance) setGuidance(outcome.guidance);
      }
    } catch {
      if (soundEnabledRef.current) playBeep('error');
      setStatus('Could not decode barcode from image.');
    } finally {
      URL.revokeObjectURL(url);
      e.target.value = '';
    }
  };

  if (!open) return null;

  // Build SVG highlight overlay from decoder result points (when available)
  const renderDetectionOverlay = () => {
    if (!lastDetection || !lastDetection.points?.length || !lastDetection.roiW || !lastDetection.roiH) {
      return null;
    }
    const pts = lastDetection.points.map((p) => `${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(' ');
    const stroke = lastDetection.ok ? '#00FF88' : '#F87171';
    return (
      <svg
        viewBox={`0 0 ${lastDetection.roiW} ${lastDetection.roiH}`}
        className="absolute inset-0 w-full h-full pointer-events-none"
        preserveAspectRatio="xMidYMid meet"
      >
        <polyline
          points={pts}
          fill="none"
          stroke={stroke}
          strokeWidth={Math.max(4, lastDetection.roiW * 0.012)}
          strokeLinecap="round"
          strokeLinejoin="round"
        />
        {lastDetection.points.map((p, idx) => (
          <circle
            key={idx}
            cx={p.x}
            cy={p.y}
            r={Math.max(5, lastDetection.roiW * 0.014)}
            fill={stroke}
          />
        ))}
      </svg>
    );
  };

  return (
    <div
      className="fixed inset-0 z-50 bg-black/75 flex items-center justify-center p-4"
      role="dialog"
      aria-modal="true"
      aria-label="360° Barcode Scanner"
    >
      <div className="w-full max-w-3xl bg-[#0F172A] text-white rounded-3xl overflow-hidden shadow-2xl border border-emerald-400/20">
        {/* Header */}
        <div className="px-5 py-3.5 border-b border-white/10 flex items-center justify-between gap-2">
          <div className="flex items-center gap-2.5 min-w-0">
            <div className="w-7 h-7 rounded-lg bg-[#00FF88]/15 flex items-center justify-center shrink-0">
              <Camera className="w-4 h-4 text-[#00FF88]" />
            </div>
            <div className="min-w-0">
              <div className="flex items-center gap-2 font-bold text-sm leading-tight">
                <span>360° Barcode Scanner</span>
                <span className="text-[11px] px-2 py-0.5 rounded-full bg-[#00FF88]/15 text-[#00FF88] whitespace-nowrap">
                  {scanCount} scans
                </span>
              </div>
              <div className="text-[11px] text-emerald-200/80 truncate">
                Scan your barcode from any angle
              </div>
            </div>
          </div>

          <div className="flex items-center gap-1.5 shrink-0">
            {devices.length > 1 && (
              <select
                value={selectedDeviceId}
                onChange={(e) => setSelectedDeviceId(e.target.value)}
                className="h-8 px-2 rounded-lg bg-white/10 text-xs text-white border border-white/15"
              >
                {devices.map((d, i) => (
                  <option key={d.deviceId} value={d.deviceId} className="text-black">
                    {d.label || `Camera ${i + 1}`}
                  </option>
                ))}
              </select>
            )}
            {torchSupported && (
              <button
                type="button"
                onClick={toggleTorch}
                aria-label="Toggle torch"
                className="p-1.5 rounded-lg hover:bg-white/10 cursor-pointer"
              >
                {torchEnabled ? (
                  <Flashlight className="w-4 h-4 text-[#00FF88]" />
                ) : (
                  <FlashlightOff className="w-4 h-4 text-gray-300" />
                )}
              </button>
            )}
            <button
              type="button"
              onClick={() => setSoundEnabled((s) => !s)}
              aria-label="Toggle sound"
              className="p-1.5 rounded-lg hover:bg-white/10 cursor-pointer"
            >
              {soundEnabled ? (
                <Volume2 className="w-4 h-4 text-[#00FF88]" />
              ) : (
                <VolumeX className="w-4 h-4 text-gray-400" />
              )}
            </button>
            <button
              type="button"
              onClick={onClose}
              aria-label="Close scanner"
              className="p-1.5 rounded-lg hover:bg-white/10 cursor-pointer"
            >
              <X className="w-4 h-4" />
            </button>
          </div>
        </div>

        {/* Body */}
        <div className="grid grid-cols-1 md:grid-cols-[1.35fr_1fr] gap-4 p-4">
          <div className="space-y-3">
            <div className="relative rounded-2xl overflow-hidden bg-black aspect-[4/3] sm:aspect-video flex items-center justify-center">
              <video
                ref={videoRef}
                className="w-full h-full object-cover"
                muted
                playsInline
              />

              {/* Square 360-degree scanning reticle */}
              <div className="pointer-events-none absolute inset-0 flex items-center justify-center p-4">
                <div
                  className={`relative aspect-square h-[78%] max-w-[78%] rounded-2xl transition-all duration-200 ${
                    successFlash
                      ? 'border-2 border-[#00FF88] shadow-[0_0_28px_rgba(0,255,136,0.75)] bg-[#00FF88]/5'
                      : 'border border-[#00FF88]/35 shadow-[0_0_20px_rgba(0,255,136,0.18)]'
                  }`}
                >
                  {/* Subtle rotating 360° guide ring */}
                  <div className="absolute -inset-2 rounded-full border border-dashed border-[#00FF88]/20 arppb-scan-ring" />

                  {/* Neon emerald corner brackets */}
                  <span className="absolute -top-0.5 -left-0.5 w-7 h-7 border-t-[3px] border-l-[3px] border-[#00FF88] rounded-tl-xl shadow-[0_0_10px_rgba(0,255,136,0.55)]" />
                  <span className="absolute -top-0.5 -right-0.5 w-7 h-7 border-t-[3px] border-r-[3px] border-[#00FF88] rounded-tr-xl shadow-[0_0_10px_rgba(0,255,136,0.55)]" />
                  <span className="absolute -bottom-0.5 -left-0.5 w-7 h-7 border-b-[3px] border-l-[3px] border-[#00FF88] rounded-bl-xl shadow-[0_0_10px_rgba(0,255,136,0.55)]" />
                  <span className="absolute -bottom-0.5 -right-0.5 w-7 h-7 border-b-[3px] border-r-[3px] border-[#00FF88] rounded-br-xl shadow-[0_0_10px_rgba(0,255,136,0.55)]" />

                  {/* Animated top-to-bottom emerald laser */}
                  <div className="arppb-laser-line-360" />

                  {/* 360° badge */}
                  <div className="absolute top-2 right-2 inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-black/55 text-[10px] font-semibold text-[#00FF88] border border-[#00FF88]/30">
                    <Compass className="w-3 h-3" />
                    <span>360°</span>
                  </div>

                  {/* Decoder coordinate highlight */}
                  {renderDetectionOverlay()}

                  {/* Animated checkmark on successful detection */}
                  {successFlash && (
                    <div className="absolute inset-0 flex items-center justify-center">
                      <div className="w-12 h-12 rounded-full bg-[#00FF88] text-[#052E16] flex items-center justify-center shadow-[0_0_24px_rgba(0,255,136,0.85)] arppb-success-pop">
                        <CheckCircle2 className="w-7 h-7 stroke-[2.5]" />
                      </div>
                    </div>
                  )}
                </div>
              </div>

              {error && (
                <div className="absolute inset-0 bg-black/80 flex items-center justify-center p-4 text-center text-xs text-red-300">
                  {error}
                </div>
              )}
            </div>

            <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
              <div className="min-w-0">
                <div className="text-[#D1FAE5] font-medium truncate">{status}</div>
                {lastDetection && (
                  <div className="text-[10px] text-emerald-300/80">
                    {lastDetection.format} • {lastDetection.angle}° • {lastDetection.elapsedMs}ms
                  </div>
                )}
                {!lastDetection && guidance && (
                  <div className="text-[11px] text-amber-300/90 mt-0.5">{guidance}</div>
                )}
              </div>
              <label className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-white/10 hover:bg-white/15 cursor-pointer font-semibold shrink-0">
                <Upload className="w-3.5 h-3.5 text-[#00FF88]" />
                <span>Decode Image</span>
                <input
                  type="file"
                  accept="image/*"
                  onChange={handleImageUpload}
                  className="hidden"
                />
              </label>
            </div>
          </div>

          <div className="bg-white/5 rounded-2xl p-3 flex flex-col justify-between space-y-3">
            <div className="space-y-2">
              <div className="flex items-center justify-between text-xs font-bold">
                <span>Recent Scans</span>
                {recentScans.length > 0 && onUndoLast && (
                  <button
                    type="button"
                    onClick={onUndoLast}
                    className="inline-flex items-center gap-1 text-[11px] text-[#00FF88] cursor-pointer"
                  >
                    <RotateCcw className="w-3 h-3" /> Undo Last
                  </button>
                )}
              </div>
              {recentScans.length === 0 ? (
                <div className="text-xs text-gray-400 py-8 text-center">No scans yet.</div>
              ) : (
                <div className="space-y-2 max-h-52 overflow-y-auto">
                  {recentScans.map((p) => (
                    <div
                      key={p.id}
                      className="flex items-center justify-between gap-2 bg-white/10 rounded-xl p-2 text-xs"
                    >
                      <div className="min-w-0">
                        <div className="font-bold truncate">{p.name}</div>
                        <div className="text-[10px] text-gray-300">
                          {p.barcode || p.sku}
                          {p.sellingPrice != null ? ` • ₹${Number(p.sellingPrice).toFixed(2)}` : ''}
                        </div>
                      </div>
                      <CheckCircle2 className="w-4 h-4 text-[#00FF88] shrink-0" />
                    </div>
                  ))}
                </div>
              )}
            </div>
            <button
              type="button"
              onClick={onClose}
              className="w-full py-2.5 rounded-xl bg-[#008A45] hover:bg-[#00552D] text-xs font-bold cursor-pointer"
            >
              Continue Billing
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
