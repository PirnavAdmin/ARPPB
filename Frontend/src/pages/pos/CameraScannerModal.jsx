import React, { useEffect, useRef, useState, useCallback } from 'react';
import { BrowserMultiFormatReader } from '@zxing/browser';
import { X, Camera, Volume2, VolumeX, Upload, RotateCcw, CheckCircle2 } from 'lucide-react';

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

export default function CameraScannerModal({ open, onClose, onBarcodeDetected, recentScans = [], onUndoLast }) {
  const videoRef = useRef(null);
  const controlsRef = useRef(null);
  const lastCodeRef = useRef('');
  const lastTimeRef = useRef(0);

  const [devices, setDevices] = useState([]);
  const [selectedDeviceId, setSelectedDeviceId] = useState('');
  const [soundEnabled, setSoundEnabled] = useState(true);
  const [status, setStatus] = useState('Position the barcode inside the frame');
  const [scanCount, setScanCount] = useState(0);
  const [error, setError] = useState('');

  const stopScanner = useCallback(() => {
    try {
      controlsRef.current?.stop();
    } catch {
      // Ignore stop errors
    }
    controlsRef.current = null;
    if (videoRef.current?.srcObject) {
      videoRef.current.srcObject.getTracks().forEach((t) => t.stop());
      videoRef.current.srcObject = null;
    }
  }, []);

  const handleDecoded = useCallback(async (codeText) => {
    const code = String(codeText || '').trim();
    if (!code) return;
    const now = Date.now();
    // Prevent stationary barcode from triggering repeatedly within 2.2s
    if (code === lastCodeRef.current && now - lastTimeRef.current < 2200) return;
    lastCodeRef.current = code;
    lastTimeRef.current = now;
    setStatus(`Checking product (${code})...`);
    const ok = await onBarcodeDetected?.(code);
    if (ok) {
      if (soundEnabled) playBeep('success');
      setScanCount((c) => c + 1);
      setStatus(`Added ${code}`);
    } else {
      if (soundEnabled) playBeep('error');
      setStatus(`Product not found for barcode: ${code}`);
    }
  }, [onBarcodeDetected, soundEnabled]);

  useEffect(() => {
    if (!open) {
      stopScanner();
      return undefined;
    }

    let cancelled = false;
    const reader = new BrowserMultiFormatReader();
    setError('');
    setStatus('Position the barcode inside the frame');

    BrowserMultiFormatReader.listVideoInputDevices()
      .then((list) => {
        if (cancelled) return;
        setDevices(list);
        const deviceId = selectedDeviceId || list[0]?.deviceId || undefined;
        if (!videoRef.current) return;
        reader.decodeFromVideoDevice(deviceId, videoRef.current, (result) => {
          if (result && !cancelled) {
            handleDecoded(result.getText());
          }
        }).then((controls) => {
          if (cancelled) controls?.stop();
          else controlsRef.current = controls;
        }).catch(() => {
          if (!cancelled) setError('Camera permission denied or camera unavailable.');
        });
      })
      .catch(() => {
        if (!cancelled) setError('Unable to access camera devices.');
      });

    return () => {
      cancelled = true;
      stopScanner();
    };
  }, [open, selectedDeviceId, stopScanner, handleDecoded]);

  const handleImageUpload = async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const url = URL.createObjectURL(file);
    try {
      const reader = new BrowserMultiFormatReader();
      const result = await reader.decodeFromImageUrl(url);
      await handleDecoded(result.getText());
    } catch {
      if (soundEnabled) playBeep('error');
      setStatus('Could not decode barcode from image.');
    } finally {
      URL.revokeObjectURL(url);
      e.target.value = '';
    }
  };

  if (!open) return null;

  return (
    <div className="fixed inset-0 z-50 bg-black/70 flex items-center justify-center p-4" role="dialog" aria-modal="true" aria-label="Scan Product Barcode">
      <div className="w-full max-w-3xl bg-[#111827] text-white rounded-3xl overflow-hidden shadow-2xl border border-white/10">
        <div className="px-5 py-3.5 border-b border-white/10 flex items-center justify-between gap-2">
          <div className="flex items-center gap-2 font-bold text-sm">
            <Camera className="w-4 h-4 text-[#00FF88]" />
            <span>Scan Product Barcode</span>
            <span className="text-[11px] px-2 py-0.5 rounded-full bg-[#00FF88]/15 text-[#00FF88]">{scanCount} scans</span>
          </div>
          <div className="flex items-center gap-2">
            {devices.length > 1 && (
              <select
                value={selectedDeviceId}
                onChange={(e) => setSelectedDeviceId(e.target.value)}
                className="h-8 px-2 rounded-lg bg-white/10 text-xs text-white border border-white/15"
              >
                {devices.map((d, i) => (
                  <option key={d.deviceId} value={d.deviceId} className="text-black">{d.label || `Camera ${i + 1}`}</option>
                ))}
              </select>
            )}
            <button type="button" onClick={() => setSoundEnabled((s) => !s)} aria-label="Toggle sound" className="p-1.5 rounded-lg hover:bg-white/10 cursor-pointer">
              {soundEnabled ? <Volume2 className="w-4 h-4 text-[#00FF88]" /> : <VolumeX className="w-4 h-4 text-gray-400" />}
            </button>
            <button type="button" onClick={onClose} aria-label="Close scanner" className="p-1.5 rounded-lg hover:bg-white/10 cursor-pointer">
              <X className="w-4 h-4" />
            </button>
          </div>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-[1.35fr_1fr] gap-4 p-4">
          <div className="space-y-3">
            <div className="relative rounded-2xl overflow-hidden bg-black aspect-video flex items-center justify-center">
              <video ref={videoRef} className="w-full h-full object-cover" muted playsInline />
              {/* Center scanning frame + moving #00FF88 laser */}
              <div className="pointer-events-none absolute inset-0 flex items-center justify-center">
                <div className="relative w-4/5 h-36 rounded-xl border-2 border-[#00FF88]/80 shadow-[0_0_20px_rgba(0,255,136,0.25)] overflow-hidden">
                  <div className="arppb-laser-line" />
                </div>
              </div>
              {error && (
                <div className="absolute inset-0 bg-black/80 flex items-center justify-center p-4 text-center text-xs text-red-300">
                  {error}
                </div>
              )}
            </div>
            <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
              <span className="text-[#D1FAE5] font-medium">{status}</span>
              <label className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-white/10 hover:bg-white/15 cursor-pointer font-semibold">
                <Upload className="w-3.5 h-3.5 text-[#00FF88]" />
                <span>Decode Image</span>
                <input type="file" accept="image/*" onChange={handleImageUpload} className="hidden" />
              </label>
            </div>
          </div>

          <div className="bg-white/5 rounded-2xl p-3 flex flex-col justify-between space-y-3">
            <div className="space-y-2">
              <div className="flex items-center justify-between text-xs font-bold">
                <span>Recent Scans</span>
                {recentScans.length > 0 && onUndoLast && (
                  <button type="button" onClick={onUndoLast} className="inline-flex items-center gap-1 text-[11px] text-[#00FF88] cursor-pointer">
                    <RotateCcw className="w-3 h-3" /> Undo Last
                  </button>
                )}
              </div>
              {recentScans.length === 0 ? (
                <div className="text-xs text-gray-400 py-8 text-center">No scans yet.</div>
              ) : (
                <div className="space-y-2 max-h-52 overflow-y-auto">
                  {recentScans.map((p) => (
                    <div key={p.id} className="flex items-center justify-between gap-2 bg-white/10 rounded-xl p-2 text-xs">
                      <div className="min-w-0">
                        <div className="font-bold truncate">{p.name}</div>
                        <div className="text-[10px] text-gray-300">{p.barcode || p.sku}</div>
                      </div>
                      <CheckCircle2 className="w-4 h-4 text-[#00FF88] shrink-0" />
                    </div>
                  ))}
                </div>
              )}
            </div>
            <button type="button" onClick={onClose} className="w-full py-2.5 rounded-xl bg-[#008A45] hover:bg-[#00552D] text-xs font-bold cursor-pointer">
              Continue Billing
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
