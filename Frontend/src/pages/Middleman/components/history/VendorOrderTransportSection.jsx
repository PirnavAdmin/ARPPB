import React, { useEffect, useRef, useState } from 'react';
import {
  Truck,
  Save,
  Send,
  PackageCheck,
  Navigation,
  Pause,
  Play,
  Square,
  CheckCircle2,
  AlertCircle,
  Clock,
} from 'lucide-react';
import api from '../../../../API/Config';
import LiveTrackingMap, { getValidLatLng, haversineKm } from '../../../../components/tracking/LiveTrackingMap';

const EMPTY_FORM = {
  transporterName: '',
  vehicleNumber: '',
  driverName: '',
  driverContact: '',
  lrNumber: '',
  dispatchDate: '',
  expectedDeliveryDate: '',
  transportCharges: '',
  notes: '',
};

function formatTs(ts) {
  if (!ts) return '—';
  const d = new Date(ts);
  if (Number.isNaN(d.getTime())) return '—';
  return d.toLocaleString('en-IN', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

function formatDuration(seconds) {
  if (!Number.isFinite(seconds) || seconds <= 0) return '—';
  const mins = Math.round(seconds / 60);
  if (mins < 60) return `${mins} min`;
  const hrs = Math.floor(mins / 60);
  const rem = mins % 60;
  return rem > 0 ? `${hrs}h ${rem}m` : `${hrs}h`;
}

function formatEtaTimeIst(seconds) {
  if (!Number.isFinite(seconds) || seconds <= 0) return '—';
  const eta = new Date(Date.now() + seconds * 1000);
  return eta.toLocaleTimeString('en-IN', {
    timeZone: 'Asia/Kolkata',
    hour: '2-digit',
    minute: '2-digit',
  }) + ' IST';
}

const GEOCODE_CACHE = new Map();

async function geocodeAddressFallback(address) {
  const segments = Array.from(
    new Set(
      String(address || '')
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean)
    )
  );
  if (segments.length === 0) return null;

  const full = segments.join(', ');
  if (GEOCODE_CACHE.has(full)) return GEOCODE_CACHE.get(full);

  const asciiSegments = Array.from(
    new Set(
      segments
        .map((s) => s.replace(/[^\x20-\x7E]/g, ' ').trim())
        .filter(Boolean)
    )
  );
  const candidates = [full];
  if (asciiSegments.length > 0) {
    const asciiFull = asciiSegments.join(', ');
    if (!candidates.includes(asciiFull)) candidates.push(asciiFull);
    if (asciiSegments.length >= 3) {
      const tail = asciiSegments.slice(-3).join(', ');
      if (!candidates.includes(tail)) candidates.push(tail);
    }
  }
  const pinMatch = full.match(/\b([1-9]\d{5})\b/);
  if (pinMatch) {
    const pinQuery = `${pinMatch[1]}, India`;
    if (!candidates.includes(pinQuery)) candidates.push(pinQuery);
  }

  for (const query of candidates) {
    try {
      const resp = await fetch(
        `https://nominatim.openstreetmap.org/search?format=json&limit=1&countrycodes=in&q=${encodeURIComponent(query)}`
      );
      if (!resp.ok) continue;
      const json = await resp.json();
      if (Array.isArray(json) && json.length > 0) {
        const lat = Number(json[0].lat);
        const lng = Number(json[0].lon);
        if (Number.isFinite(lat) && Number.isFinite(lng) && !(lat === 0 && lng === 0)) {
          const coords = [lat, lng];
          GEOCODE_CACHE.set(full, coords);
          return coords;
        }
      }
    } catch {
      // Try next fallback candidate
    }
  }
  return null;
}

export const VendorOrderTransportSection = ({ order, isAccepted, onDispatchUpdated }) => {
  const orderId = order?.orderId ?? order?.orderCode ?? order?.saleId;
  const source = order?.isCustomer ? 'customer' : 'vendor';
  const basePath = `/api/v1/middleman/transaction-history/incoming/${source}/${encodeURIComponent(orderId || '')}`;
  const [dispatch, setDispatch] = useState(null);
  const [form, setForm] = useState(EMPTY_FORM);
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [dispatching, setDispatching] = useState(false);
  const [delivering, setDelivering] = useState(false);
  const [trackingBusy, setTrackingBusy] = useState(false);
  const [errors, setErrors] = useState({});
  const [feedback, setFeedback] = useState(null);
  const [gpsError, setGpsError] = useState(null);
  const [localGpsPos, setLocalGpsPos] = useState(null);
  const [gpsAccuracy, setGpsAccuracy] = useState(null);
  const [gpsStatus, setGpsStatus] = useState('Idle');
  const [syncStatus, setSyncStatus] = useState('Idle');
  const [localRoutePoints, setLocalRoutePoints] = useState([]);
  const [geocodedDestPos, setGeocodedDestPos] = useState(null);
  const [routeMetrics, setRouteMetrics] = useState({ distanceKm: null, durationSec: null, trafficDelayMinutes: null, isTrafficAware: false, status: 'idle' });
  const watchIdRef = useRef(null);
  const lastPushRef = useRef(0);
  const sessionIdRef = useRef('');

  const stopGpsWatcher = () => {
    if (watchIdRef.current !== null && typeof navigator !== 'undefined' && navigator.geolocation) {
      navigator.geolocation.clearWatch(watchIdRef.current);
      watchIdRef.current = null;
    }
  };

  useEffect(() => {
    return () => stopGpsWatcher();
  }, []);

  useEffect(() => {
    stopGpsWatcher();
    setLocalGpsPos(null);
    setGpsAccuracy(null);
    setGpsStatus('Idle');
    setSyncStatus('Idle');
    setLocalRoutePoints([]);
    setGeocodedDestPos(null);
    setRouteMetrics({ distanceKm: null, durationSec: null, trafficDelayMinutes: null, isTrafficAware: false, status: 'idle' });
    lastPushRef.current = 0;
    if (!orderId || !isAccepted) {
      setDispatch(null);
      setForm(EMPTY_FORM);
      setErrors({});
      setFeedback(null);
      setGpsError(null);
      return;
    }

    let cancelled = false;
    setLoading(true);
    api
      .get(`${basePath}/dispatch`)
      .then((res) => {
        if (cancelled) return;
        const data = res?.data?.data ?? null;
        setDispatch(data);
        if (data) {
          setForm({
            transporterName: data.transporterName || '',
            vehicleNumber: data.vehicleNumber || '',
            driverName: data.driverName || '',
            driverContact: data.driverContact || '',
            lrNumber: data.lrNumber || '',
            dispatchDate: data.dispatchDate || '',
            expectedDeliveryDate: data.expectedDeliveryDate || '',
            transportCharges: data.transportCharges ?? '',
            notes: data.notes || '',
          });
          if (data.trackingStatus === 'Live Tracking' && data.shipmentStatus !== 'Delivered') {
            startGpsWatcher(data.trackingSessionId || '');
          }
        } else {
          setForm(EMPTY_FORM);
        }
      })
      .catch(() => {
        if (!cancelled) setDispatch(null);
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });

    return () => {
      cancelled = true;
    };
  }, [orderId, isAccepted]);

  const pushPositionToBackend = async (pos, sessionId) => {
    const lat = Number(pos.coords.latitude.toFixed(7));
    const lng = Number(pos.coords.longitude.toFixed(7));
    setLocalGpsPos([lat, lng]);
    setGpsAccuracy(Number.isFinite(pos.coords.accuracy) ? Math.round(pos.coords.accuracy) : null);
    setGpsStatus('Active');
    setGpsError(null);
    setLocalRoutePoints((prev) => [...prev.slice(-499), { latitude: lat, longitude: lng }]);

    const now = Date.now();
    if (now - lastPushRef.current < 8000) return;
    lastPushRef.current = now;
    setSyncStatus('Syncing...');
    try {
      const res = await api.post(`${basePath}/tracking/location`, {
        sessionId: sessionId || sessionIdRef.current || '',
        latitude: lat,
        longitude: lng,
      });
      const updated = res?.data?.data;
      if (updated) {
        setDispatch((prev) => ({
          ...prev,
          ...updated,
          deliveryAddress: updated.deliveryAddress ?? prev?.deliveryAddress,
          deliveryLatitude: updated.deliveryLatitude ?? prev?.deliveryLatitude,
          deliveryLongitude: updated.deliveryLongitude ?? prev?.deliveryLongitude,
        }));
      }
      setSyncStatus('Synced');
      setGpsError(null);
    } catch {
      setSyncStatus('Retry pending');
      setGpsError('Temporary network issue sending GPS location.');
    }
  };

  const startGpsWatcher = (sessionId) => {
    if (typeof navigator === 'undefined' || !navigator.geolocation) {
      setGpsStatus('Unsupported');
      setGpsError('Geolocation is not supported by this browser.');
      return;
    }
    stopGpsWatcher();
    sessionIdRef.current = sessionId || '';
    setGpsStatus('Acquiring GPS...');
    setGpsError(null);

    navigator.geolocation.getCurrentPosition(
      (pos) => pushPositionToBackend(pos, sessionIdRef.current),
      (err) => {
        setGpsStatus('Permission Denied');
        setGpsError(err?.message || 'Location permission denied or unavailable.');
      },
      { enableHighAccuracy: true, maximumAge: 5000, timeout: 15000 }
    );

    watchIdRef.current = navigator.geolocation.watchPosition(
      (pos) => pushPositionToBackend(pos, sessionIdRef.current),
      (err) => {
        setGpsStatus('Signal Lost');
        setGpsError(err?.message || 'Location permission denied or unavailable.');
      },
      { enableHighAccuracy: true, maximumAge: 5000, timeout: 15000 }
    );
  };

  const rawDestPos =
    getValidLatLng(dispatch?.deliveryLatitude, dispatch?.deliveryLongitude) ||
    getValidLatLng(order?.deliveryLatitude, order?.deliveryLongitude);
  const rawDestAddress = dispatch?.deliveryAddress || order?.deliveryAddress || '';

  useEffect(() => {
    if (rawDestPos || !rawDestAddress) {
      setGeocodedDestPos(null);
      return;
    }
    let cancelled = false;
    geocodeAddressFallback(rawDestAddress).then((coords) => {
      if (!cancelled && coords) {
        setGeocodedDestPos(coords);
      }
    });
    return () => {
      cancelled = true;
    };
  }, [rawDestPos?.[0], rawDestPos?.[1], rawDestAddress]);

  if (!isAccepted) {
    return (
      <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F5FAF8] text-xs text-[#64748B] flex items-center gap-2">
        <Clock className="w-4 h-4 text-[#0F766E] shrink-0" />
        <span>Accept the {order?.isCustomer ? 'Customer' : 'Vendor'} purchase order first to enter transport &amp; dispatch details.</span>
      </div>
    );
  }

  const validate = () => {
    const next = {};
    if (!form.transporterName.trim()) next.transporterName = 'Transporter name is required.';
    if (!form.vehicleNumber.trim()) next.vehicleNumber = 'Vehicle number is required.';
    if (!form.driverName.trim()) next.driverName = 'Driver name is required.';
    if (!/^[6-9]\d{9}$/.test(form.driverContact.replace(/\D/g, ''))) {
      next.driverContact = 'Enter a valid 10-digit driver mobile number.';
    }
    if (!form.lrNumber.trim()) next.lrNumber = 'LR / Consignment number is required.';
    if (!form.dispatchDate) next.dispatchDate = 'Dispatch date is required.';
    if (!form.expectedDeliveryDate) next.expectedDeliveryDate = 'Expected delivery date is required.';
    if (form.dispatchDate && form.expectedDeliveryDate && form.expectedDeliveryDate < form.dispatchDate) {
      next.expectedDeliveryDate = 'Expected delivery date cannot be earlier than dispatch date.';
    }
    if (form.transportCharges !== '' && Number(form.transportCharges) < 0) {
      next.transportCharges = 'Transport charges cannot be negative.';
    }
    setErrors(next);
    return Object.keys(next).length === 0;
  };

  const handleSave = async () => {
    if (!validate()) return;
    setSaving(true);
    setFeedback(null);
    try {
      const res = await api.put(
        `${basePath}/dispatch`,
        {
          ...form,
          driverContact: form.driverContact.replace(/\D/g, ''),
          transportCharges: Number(form.transportCharges) || 0,
        }
      );
      setDispatch(res?.data?.data ?? null);
      setFeedback({ type: 'success', text: 'Transport details saved successfully.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.response?.data?.message || 'Failed to save transport details.' });
    } finally {
      setSaving(false);
    }
  };

  const handleMarkDispatched = async () => {
    setDispatching(true);
    setFeedback(null);
    try {
      const res = await api.post(
        `${basePath}/dispatch/mark-dispatched`
      );
      const updated = res?.data?.data ?? null;
      setDispatch(updated);
      onDispatchUpdated?.(updated);
      setFeedback({ type: 'success', text: 'Order marked as Dispatched.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.response?.data?.message || 'Save transport details before dispatching.' });
    } finally {
      setDispatching(false);
    }
  };

  const handleMarkDelivered = async () => {
    setDelivering(true);
    setFeedback(null);
    try {
      const res = await api.post(`${basePath}/dispatch/mark-delivered`);
      stopGpsWatcher();
      const updated = res?.data?.data ?? null;
      setDispatch(updated);
      onDispatchUpdated?.(updated);
      setFeedback({ type: 'success', text: res?.data?.message || 'Order marked as Delivered.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.response?.data?.message || 'Unable to mark order as Delivered.' });
    } finally {
      setDelivering(false);
    }
  };

  const handleTrackingAction = async (action) => {
    setTrackingBusy(true);
    setFeedback(null);
    try {
      const res = await api.post(
        `${basePath}/tracking/${action}`
      );
      const updated = res?.data?.data ?? null;
      setDispatch((prev) => (updated ? {
        ...prev,
        ...updated,
        deliveryAddress: updated.deliveryAddress ?? prev?.deliveryAddress,
        deliveryLatitude: updated.deliveryLatitude ?? prev?.deliveryLatitude,
        deliveryLongitude: updated.deliveryLongitude ?? prev?.deliveryLongitude,
        routePoints: updated.routePoints ?? prev?.routePoints,
      } : prev));
      if (action === 'start' || action === 'resume') {
        lastPushRef.current = 0;
        startGpsWatcher(updated?.trackingSessionId || '');
      } else if (action === 'pause' || action === 'stop') {
        stopGpsWatcher();
        setGpsStatus(action === 'pause' ? 'Paused' : 'Stopped');
      }
      setFeedback({ type: 'success', text: res?.data?.message || 'Tracking status updated.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.response?.data?.message || err?.message || 'Unable to update tracking.' });
    } finally {
      setTrackingBusy(false);
    }
  };

  const isDispatched = dispatch?.shipmentStatus === 'Dispatched' || dispatch?.shipmentStatus === 'Delivered';
  const isDelivered = dispatch?.shipmentStatus === 'Delivered';
  const trackingStatus = dispatch?.trackingStatus || 'Tracking Not Started';

  return (
    <div className="p-4 rounded-2xl border border-[#E2E8F0] bg-[#F5FAF8] space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <div className="w-8 h-8 rounded-lg bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
            <Truck className="w-4 h-4" />
          </div>
          <div>
            <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E]">
              Transport &amp; Dispatch Details
            </h4>
            <p className="text-[11px] text-[#64748B]">
              Shipment: <strong className="text-[#1F2937]">{dispatch?.shipmentStatus || 'Not Added'}</strong>
              {' • '}
              Tracking: <strong className="text-[#0F766E]">{trackingStatus}</strong>
            </p>
          </div>
        </div>
        {dispatch?.lastLocationAt && (
          <span className="text-[11px] text-[#64748B]">
            Last GPS: <strong className="text-[#1F2937]">{formatTs(dispatch.lastLocationAt)}</strong>
          </span>
        )}
      </div>

      {feedback && (
        <div
          className={`p-2.5 rounded-xl text-xs font-semibold flex items-center gap-2 ${
            feedback.type === 'success'
              ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
              : 'bg-rose-50 text-rose-700 border border-rose-200'
          }`}
        >
          {feedback.type === 'success' ? <CheckCircle2 className="w-4 h-4 shrink-0" /> : <AlertCircle className="w-4 h-4 shrink-0" />}
          <span>{feedback.text}</span>
        </div>
      )}

      {gpsError && (
        <div className="p-2.5 rounded-xl text-xs font-semibold bg-amber-50 text-amber-800 border border-amber-200 flex items-center gap-2">
          <AlertCircle className="w-4 h-4 shrink-0" />
          <span>{gpsError}</span>
        </div>
      )}

      {loading ? (
        <div className="text-xs text-[#64748B] py-4">Loading transport details...</div>
      ) : (
        <>
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3 text-xs">
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Transporter / Company Name *</label>
              <input
                type="text"
                disabled={isDelivered}
                value={form.transporterName}
                onChange={(e) => setForm((p) => ({ ...p, transporterName: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
                placeholder="e.g. Sri Sai Logistics"
              />
              {errors.transporterName && <span className="text-[11px] text-rose-600">{errors.transporterName}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Lorry / Vehicle Number *</label>
              <input
                type="text"
                disabled={isDelivered}
                value={form.vehicleNumber}
                onChange={(e) => setForm((p) => ({ ...p, vehicleNumber: e.target.value.toUpperCase() }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white uppercase"
                placeholder="e.g. AP07TH1234"
              />
              {errors.vehicleNumber && <span className="text-[11px] text-rose-600">{errors.vehicleNumber}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Driver Name *</label>
              <input
                type="text"
                disabled={isDelivered}
                value={form.driverName}
                onChange={(e) => setForm((p) => ({ ...p, driverName: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
              />
              {errors.driverName && <span className="text-[11px] text-rose-600">{errors.driverName}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Driver Contact Number *</label>
              <input
                type="tel"
                disabled={isDelivered}
                value={form.driverContact}
                onChange={(e) => setForm((p) => ({ ...p, driverContact: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
                placeholder="10-digit mobile"
              />
              {errors.driverContact && <span className="text-[11px] text-rose-600">{errors.driverContact}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">LR / Consignment Number *</label>
              <input
                type="text"
                disabled={isDelivered}
                value={form.lrNumber}
                onChange={(e) => setForm((p) => ({ ...p, lrNumber: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
              />
              {errors.lrNumber && <span className="text-[11px] text-rose-600">{errors.lrNumber}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Transport Charges (₹)</label>
              <input
                type="number"
                min="0"
                disabled={isDelivered}
                value={form.transportCharges}
                onChange={(e) => setForm((p) => ({ ...p, transportCharges: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
              />
              {errors.transportCharges && <span className="text-[11px] text-rose-600">{errors.transportCharges}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Dispatch Date *</label>
              <input
                type="date"
                disabled={isDelivered}
                value={form.dispatchDate}
                onChange={(e) => setForm((p) => ({ ...p, dispatchDate: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
              />
              {errors.dispatchDate && <span className="text-[11px] text-rose-600">{errors.dispatchDate}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Expected Delivery Date *</label>
              <input
                type="date"
                disabled={isDelivered}
                value={form.expectedDeliveryDate}
                onChange={(e) => setForm((p) => ({ ...p, expectedDeliveryDate: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
              />
              {errors.expectedDeliveryDate && <span className="text-[11px] text-rose-600">{errors.expectedDeliveryDate}</span>}
            </div>
            <div>
              <label className="block font-semibold text-[#1F2937] mb-1">Additional Notes</label>
              <input
                type="text"
                disabled={isDelivered}
                value={form.notes}
                onChange={(e) => setForm((p) => ({ ...p, notes: e.target.value }))}
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white"
                placeholder="Optional instructions"
              />
            </div>
          </div>

          {!isDelivered && (
            <div className="flex flex-wrap items-center gap-2 pt-2">
              <button
                type="button"
                disabled={saving}
                onClick={handleSave}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 cursor-pointer"
              >
                <Save className="w-3.5 h-3.5" />
                <span>{saving ? 'Saving...' : 'Save Transport Details'}</span>
              </button>

              {dispatch && !isDispatched && (
                <button
                  type="button"
                  disabled={dispatching}
                  onClick={handleMarkDispatched}
                  className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-[#14B8A6] text-white hover:bg-[#0F766E] disabled:opacity-50 cursor-pointer"
                >
                  <Send className="w-3.5 h-3.5" />
                  <span>{dispatching ? 'Updating...' : 'Mark as Dispatched'}</span>
                </button>
              )}

              {isDispatched && !isDelivered && (
                <button
                  type="button"
                  disabled={delivering}
                  onClick={handleMarkDelivered}
                  className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-teal-700 text-white hover:bg-teal-800 disabled:opacity-50 cursor-pointer"
                >
                  <PackageCheck className="w-3.5 h-3.5" />
                  <span>{delivering ? 'Updating...' : 'Mark as Delivered'}</span>
                </button>
              )}

              {isDispatched && (trackingStatus === 'Tracking Not Started' || trackingStatus === 'Tracking Stopped') && (
                <button
                  type="button"
                  disabled={trackingBusy}
                  onClick={() => handleTrackingAction('start')}
                  className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-emerald-600 text-white hover:bg-emerald-700 disabled:opacity-50 cursor-pointer"
                >
                  <Navigation className="w-3.5 h-3.5" />
                  <span>Start Live Tracking</span>
                </button>
              )}

              {trackingStatus === 'Live Tracking' && (
                <>
                  <button
                    type="button"
                    disabled={trackingBusy}
                    onClick={() => handleTrackingAction('pause')}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-amber-500 text-white hover:bg-amber-600 disabled:opacity-50 cursor-pointer"
                  >
                    <Pause className="w-3.5 h-3.5" />
                    <span>Pause Tracking</span>
                  </button>
                  <button
                    type="button"
                    disabled={trackingBusy}
                    onClick={() => handleTrackingAction('stop')}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-rose-600 text-white hover:bg-rose-700 disabled:opacity-50 cursor-pointer"
                  >
                    <Square className="w-3.5 h-3.5" />
                    <span>Stop Tracking</span>
                  </button>
                </>
              )}

              {trackingStatus === 'Paused' && (
                <>
                  <button
                    type="button"
                    disabled={trackingBusy}
                    onClick={() => handleTrackingAction('resume')}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-emerald-600 text-white hover:bg-emerald-700 disabled:opacity-50 cursor-pointer"
                  >
                    <Play className="w-3.5 h-3.5" />
                    <span>Resume Tracking</span>
                  </button>
                  <button
                    type="button"
                    disabled={trackingBusy}
                    onClick={() => handleTrackingAction('stop')}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-rose-600 text-white hover:bg-rose-700 disabled:opacity-50 cursor-pointer"
                  >
                    <Square className="w-3.5 h-3.5" />
                    <span>Stop Tracking</span>
                  </button>
                </>
              )}
            </div>
          )}

          {isDelivered && (
            <div className="p-3 rounded-xl bg-emerald-50 border border-emerald-200 text-xs text-emerald-800 flex items-start gap-2">
              <CheckCircle2 className="w-4 h-4 shrink-0 mt-0.5" />
              <div>
                <div className="font-bold">Delivered on {formatTs(dispatch?.deliveredAt)}</div>
                {dispatch?.receivingRemarks && (
                  <div className="mt-0.5">Buyer Remarks: {dispatch.receivingRemarks}</div>
                )}
              </div>
            </div>
          )}

          {dispatch && (() => {
            const backendPos = getValidLatLng(dispatch?.lastLatitude, dispatch?.lastLongitude);
            const vehiclePos = localGpsPos || backendPos;
            const destPos = rawDestPos || geocodedDestPos;
            const destAddress =
              dispatch?.deliveryAddress ||
              order?.deliveryAddress ||
              (order?.isCustomer ? 'Customer address unavailable' : 'Vendor address unavailable');
            const routePts =
              localRoutePoints.length > 0
                ? localRoutePoints
                : dispatch?.routePoints || [];
            const straightKm =
              vehiclePos && destPos
                ? haversineKm(vehiclePos[0], vehiclePos[1], destPos[0], destPos[1])
                : null;

            return (
              <div className="pt-3 border-t border-[#E2E8F0] space-y-2.5">
                <div className="bg-white border border-[#CCFBF1] rounded-xl px-3 py-2 text-xs">
                  <span className="text-[10px] text-[#64748B] block">
                    {order?.isCustomer ? 'Customer Delivery Location' : 'Vendor Delivery Location'}
                  </span>
                  <span className="font-semibold text-[#1F2937]">{destAddress}</span>
                </div>

                <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-2 bg-white border border-[#CCFBF1] rounded-xl px-3 py-2.5 text-xs">
                  <div>
                    <span className="text-[10px] text-[#64748B] block">GPS Status</span>
                    <span className="font-semibold text-[#0F766E]">
                      {gpsStatus !== 'Idle' ? gpsStatus : trackingStatus}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-[#64748B] block">GPS Accuracy</span>
                    <span className="font-semibold text-[#1F2937]">
                      {gpsAccuracy != null ? `±${gpsAccuracy} m` : '—'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-[#64748B] block">Remaining Distance</span>
                    <span className="font-semibold text-[#0F766E]">
                      {routeMetrics.status === 'ok' && routeMetrics.distanceKm != null
                        ? `${routeMetrics.distanceKm} km`
                        : straightKm != null
                          ? `~${straightKm} km`
                          : '—'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-[#64748B] block">
                      {routeMetrics.isTrafficAware ? 'Live Traffic ETA' : 'Approximate ETA'}
                    </span>
                    <span className="font-semibold text-[#1F2937]">
                      {routeMetrics.status === 'ok' && Number.isFinite(routeMetrics.durationSec) && routeMetrics.durationSec > 0
                        ? formatDuration(routeMetrics.durationSec)
                        : '—'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-[#64748B] block">Expected Arrival</span>
                    <span className="font-semibold text-[#1F2937]">
                      {routeMetrics.status === 'ok' && Number.isFinite(routeMetrics.durationSec) && routeMetrics.durationSec > 0
                        ? formatEtaTimeIst(routeMetrics.durationSec)
                        : '—'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-[#64748B] block">Traffic Delay / Sync</span>
                    <span className="font-semibold text-[#1F2937]">
                      {routeMetrics.isTrafficAware && routeMetrics.trafficDelayMinutes > 0
                        ? `+${routeMetrics.trafficDelayMinutes} min`
                        : syncStatus}
                    </span>
                  </div>
                </div>

                {(vehiclePos || destPos) && (
                  <LiveTrackingMap
                    routeEndpoint={`${basePath}/tracking/route`}
                    vehiclePosition={vehiclePos}
                    destinationPosition={destPos}
                    routePoints={routePts}
                    vehicleLabel={form.vehicleNumber || dispatch?.vehicleNumber || 'Delivery Vehicle'}
                    destinationLabel={destAddress}
                    vehicleTooltip="Your Location"
                    destinationTooltip={order?.isCustomer ? 'Customer Location' : 'Vendor Location'}
                    trackingStatus={trackingStatus}
                    heightClass="h-[320px]"
                    onRouteMetricsChange={setRouteMetrics}
                  />
                )}
              </div>
            );
          })()}
        </>
      )}
    </div>
  );
};

export default VendorOrderTransportSection;
