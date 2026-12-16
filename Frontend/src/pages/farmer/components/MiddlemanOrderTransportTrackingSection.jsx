import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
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
  MapPin,
  Clock,
} from 'lucide-react';
import api from '../../../API/Config';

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

const TRUCK_ICON = L.divIcon({
  className: 'custom-truck-marker',
  html: `<div style="background:#0F766E;color:#fff;width:34px;height:34px;border-radius:9999px;display:flex;align-items:center;justify-content:center;border:3px solid #CCFBF1;box-shadow:0 2px 8px rgba(0,0,0,0.3);font-size:16px;">🚚</div>`,
  iconSize: [34, 34],
  iconAnchor: [17, 17],
});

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
    second: '2-digit',
  });
}

export default function MiddlemanOrderTransportTrackingSection({ transaction }) {
  const orderId = transaction?.orderId || transaction?.id;
  const buyerCat = String(transaction?.buyerCategory || '').toLowerCase();
  const segment =
    buyerCat === 'vendor'
      ? 'vendors'
      : buyerCat === 'customer'
        ? 'customers'
        : 'middlemen';
  const basePath = `/api/v1/farmer/orders/${segment}/${encodeURIComponent(orderId || '')}`;

  const [dispatch, setDispatch] = useState(null);
  const [points, setPoints] = useState([]);
  const [form, setForm] = useState(EMPTY_FORM);
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [statusBusy, setStatusBusy] = useState(false);
  const [trackingBusy, setTrackingBusy] = useState(false);
  const [errors, setErrors] = useState({});
  const [feedback, setFeedback] = useState(null);
  const [gpsError, setGpsError] = useState(null);

  const watchIdRef = useRef(null);
  const lastPushRef = useRef(0);
  const mapContainerRef = useRef(null);
  const mapRef = useRef(null);
  const truckMarkerRef = useRef(null);
  const routeLineRef = useRef(null);

  const stopGpsWatcher = () => {
    if (watchIdRef.current !== null && typeof navigator !== 'undefined' && navigator.geolocation) {
      navigator.geolocation.clearWatch(watchIdRef.current);
      watchIdRef.current = null;
    }
  };

  useEffect(() => {
    return () => {
      stopGpsWatcher();
      if (mapRef.current) {
        mapRef.current.remove();
        mapRef.current = null;
        truckMarkerRef.current = null;
        routeLineRef.current = null;
      }
    };
  }, []);

  useEffect(() => {
    stopGpsWatcher();
    if (!orderId) return;
    let cancelled = false;
    setLoading(true);

    api
      .get(`${basePath}/dispatch`)
      .then((res) => {
        if (cancelled) return;
        const payload = res?.data?.data ?? null;
        const d = payload?.dispatch ?? payload;
        setDispatch(d || null);
        setPoints(Array.isArray(payload?.points) ? payload.points : []);
        if (d) {
          setForm({
            transporterName: d.transporterName || '',
            vehicleNumber: d.vehicleNumber || '',
            driverName: d.driverName || '',
            driverContact: d.driverContact || '',
            lrNumber: d.lrNumber || '',
            dispatchDate: d.dispatchDate || '',
            expectedDeliveryDate: d.expectedDeliveryDate || '',
            transportCharges: d.transportCharges ?? '',
            notes: d.notes || '',
          });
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
  }, [orderId, basePath]);

  useEffect(() => {
    if (!mapContainerRef.current || !dispatch?.lastLatitude || !dispatch?.lastLongitude) return;
    const lat = Number(dispatch.lastLatitude);
    const lng = Number(dispatch.lastLongitude);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) return;

    if (!mapRef.current) {
      mapRef.current = L.map(mapContainerRef.current).setView([lat, lng], 14);
      L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '&copy; OpenStreetMap contributors',
      }).addTo(mapRef.current);
    } else {
      mapRef.current.setView([lat, lng], mapRef.current.getZoom());
    }

    if (!truckMarkerRef.current) {
      truckMarkerRef.current = L.marker([lat, lng], { icon: TRUCK_ICON }).addTo(mapRef.current);
    } else {
      truckMarkerRef.current.setLatLng([lat, lng]);
    }

    if (points.length > 1) {
      const latLngs = points
        .map((p) => [Number(p.latitude), Number(p.longitude)])
        .filter(([a, b]) => Number.isFinite(a) && Number.isFinite(b));
      if (latLngs.length > 1) {
        if (!routeLineRef.current) {
          routeLineRef.current = L.polyline(latLngs, { color: '#0F766E', weight: 4 }).addTo(mapRef.current);
        } else {
          routeLineRef.current.setLatLngs(latLngs);
        }
      }
    }
  }, [dispatch?.lastLatitude, dispatch?.lastLongitude, points]);

  const startGpsWatcher = (sessionId) => {
    if (typeof navigator === 'undefined' || !navigator.geolocation) {
      setGpsError('Geolocation is not supported by this browser.');
      return;
    }
    stopGpsWatcher();
    setGpsError(null);
    watchIdRef.current = navigator.geolocation.watchPosition(
      async (pos) => {
        const now = Date.now();
        if (now - lastPushRef.current < 8000) return;
        lastPushRef.current = now;
        const lat = Number(pos.coords.latitude.toFixed(7));
        const lng = Number(pos.coords.longitude.toFixed(7));
        try {
          const res = await api.post(`${basePath}/tracking/location`, {
            sessionId,
            latitude: lat,
            longitude: lng,
          });
          const updated = res?.data?.data;
          if (updated) setDispatch(updated);
          setPoints((prev) => [...prev, { latitude: lat, longitude: lng, recordedAt: new Date().toISOString() }]);
          setGpsError(null);
        } catch {
          setGpsError('Temporary network issue sending GPS location.');
        }
      },
      (err) => {
        setGpsError(err?.message || 'Location permission denied or unavailable.');
      },
      { enableHighAccuracy: true, maximumAge: 5000, timeout: 15000 }
    );
  };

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
      const res = await api.put(`${basePath}/dispatch`, {
        ...form,
        driverContact: form.driverContact.replace(/\D/g, ''),
        transportCharges: Number(form.transportCharges) || 0,
      });
      setDispatch(res?.data?.data ?? null);
      setFeedback({ type: 'success', text: 'Transport details saved successfully.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.response?.data?.message || 'Failed to save transport details.' });
    } finally {
      setSaving(false);
    }
  };

  const handleDispatchStatus = async (action) => {
    setStatusBusy(true);
    setFeedback(null);
    try {
      const res = await api.post(`${basePath}/dispatch/${action}`);
      const updated = res?.data?.data ?? null;
      setDispatch(updated);
      if (action === 'mark-delivered') stopGpsWatcher();
      setFeedback({ type: 'success', text: res?.data?.message || 'Shipment status updated.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.response?.data?.message || 'Failed to update shipment status.' });
    } finally {
      setStatusBusy(false);
    }
  };

  const handleTrackingAction = async (action) => {
    setTrackingBusy(true);
    setFeedback(null);
    try {
      const res = await api.post(`${basePath}/tracking/${action}`);
      const updated = res?.data?.data ?? null;
      setDispatch(updated);
      if (action === 'start' || action === 'resume') {
        startGpsWatcher(updated?.trackingSessionId || '');
      } else if (action === 'pause' || action === 'stop') {
        stopGpsWatcher();
      }
      setFeedback({ type: 'success', text: res?.data?.message || 'Tracking status updated.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.response?.data?.message || 'Unable to update tracking.' });
    } finally {
      setTrackingBusy(false);
    }
  };

  const trackingStatus = dispatch?.trackingStatus || 'Tracking Not Started';
  const shipmentStatus = dispatch?.shipmentStatus || 'Not Added';
  const isDispatched = shipmentStatus === 'Dispatched' || shipmentStatus === 'Delivered';
  const isDelivered = shipmentStatus === 'Delivered';
  const hasCoords = Boolean(dispatch?.lastLatitude && dispatch?.lastLongitude);

  return (
    <div className="space-y-4">
      {/* C. Dispatch & Transport Details */}
      <div className="bg-slate-50/70 rounded-xl border border-slate-200 p-4 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <Truck className="w-4 h-4 text-[#0F766E]" />
            <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E]">
              Dispatch &amp; Transport Details
            </h4>
          </div>
          <span className="px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#CCFBF1] text-[#0F766E]">
            {shipmentStatus}
          </span>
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

        {loading ? (
          <div className="text-xs text-slate-500 py-3">Loading transport details...</div>
        ) : (
          <>
            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3 text-xs">
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Transporter / Company Name *</label>
                <input
                  type="text"
                  disabled={isDelivered}
                  value={form.transporterName}
                  onChange={(e) => setForm((p) => ({ ...p, transporterName: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
                />
                {errors.transporterName && <span className="text-[11px] text-rose-600">{errors.transporterName}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Lorry / Vehicle Number *</label>
                <input
                  type="text"
                  disabled={isDelivered}
                  value={form.vehicleNumber}
                  onChange={(e) => setForm((p) => ({ ...p, vehicleNumber: e.target.value.toUpperCase() }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white uppercase"
                />
                {errors.vehicleNumber && <span className="text-[11px] text-rose-600">{errors.vehicleNumber}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Driver Name *</label>
                <input
                  type="text"
                  disabled={isDelivered}
                  value={form.driverName}
                  onChange={(e) => setForm((p) => ({ ...p, driverName: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
                />
                {errors.driverName && <span className="text-[11px] text-rose-600">{errors.driverName}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Driver Contact Number *</label>
                <input
                  type="tel"
                  disabled={isDelivered}
                  value={form.driverContact}
                  onChange={(e) => setForm((p) => ({ ...p, driverContact: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
                />
                {errors.driverContact && <span className="text-[11px] text-rose-600">{errors.driverContact}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">LR / Consignment Number *</label>
                <input
                  type="text"
                  disabled={isDelivered}
                  value={form.lrNumber}
                  onChange={(e) => setForm((p) => ({ ...p, lrNumber: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
                />
                {errors.lrNumber && <span className="text-[11px] text-rose-600">{errors.lrNumber}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Transport Charges (₹)</label>
                <input
                  type="number"
                  min="0"
                  disabled={isDelivered}
                  value={form.transportCharges}
                  onChange={(e) => setForm((p) => ({ ...p, transportCharges: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
                />
                {errors.transportCharges && <span className="text-[11px] text-rose-600">{errors.transportCharges}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Dispatch Date *</label>
                <input
                  type="date"
                  disabled={isDelivered}
                  value={form.dispatchDate}
                  onChange={(e) => setForm((p) => ({ ...p, dispatchDate: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
                />
                {errors.dispatchDate && <span className="text-[11px] text-rose-600">{errors.dispatchDate}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Expected Delivery Date *</label>
                <input
                  type="date"
                  disabled={isDelivered}
                  value={form.expectedDeliveryDate}
                  onChange={(e) => setForm((p) => ({ ...p, expectedDeliveryDate: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
                />
                {errors.expectedDeliveryDate && <span className="text-[11px] text-rose-600">{errors.expectedDeliveryDate}</span>}
              </div>
              <div>
                <label className="block font-semibold text-slate-700 mb-1">Additional Notes</label>
                <input
                  type="text"
                  disabled={isDelivered}
                  value={form.notes}
                  onChange={(e) => setForm((p) => ({ ...p, notes: e.target.value }))}
                  className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white"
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
                  <span>{saving ? 'Saving...' : 'Save Details'}</span>
                </button>

                {dispatch && !isDispatched && (
                  <button
                    type="button"
                    disabled={statusBusy}
                    onClick={() => handleDispatchStatus('mark-dispatched')}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-[#14B8A6] text-white hover:bg-[#0F766E] disabled:opacity-50 cursor-pointer"
                  >
                    <Send className="w-3.5 h-3.5" />
                    <span>Mark as Dispatched</span>
                  </button>
                )}

                {isDispatched && (
                  <button
                    type="button"
                    disabled={statusBusy}
                    onClick={() => handleDispatchStatus('mark-delivered')}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold bg-emerald-600 text-white hover:bg-emerald-700 disabled:opacity-50 cursor-pointer"
                  >
                    <PackageCheck className="w-3.5 h-3.5" />
                    <span>Mark as Delivered</span>
                  </button>
                )}
              </div>
            )}
          </>
        )}
      </div>

      {/* D & E. Live Vehicle Tracking */}
      <div className="bg-white rounded-xl border border-slate-200 p-4 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <Navigation className="w-4 h-4 text-[#0F766E]" />
            <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E]">
              Live Vehicle Tracking
            </h4>
          </div>
          <div className="flex items-center gap-3 text-[11px]">
            <span className="px-2.5 py-0.5 rounded-full font-semibold bg-teal-50 text-[#0F766E] border border-teal-200">
              {trackingStatus}
            </span>
            <span className="text-slate-500 inline-flex items-center gap-1">
              <Clock className="w-3 h-3" />
              Last Updated: {formatTs(dispatch?.lastLocationAt)}
            </span>
          </div>
        </div>

        {gpsError && (
          <div className="p-2.5 rounded-xl text-xs font-semibold bg-amber-50 text-amber-800 border border-amber-200 flex items-center gap-2">
            <AlertCircle className="w-4 h-4 shrink-0" />
            <span>{gpsError}</span>
          </div>
        )}

        {dispatch && !isDelivered && (
          <div className="flex flex-wrap items-center gap-2">
            {(trackingStatus === 'Tracking Not Started' || trackingStatus === 'Tracking Stopped') && (
              <button
                type="button"
                disabled={trackingBusy}
                onClick={() => handleTrackingAction('start')}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-full text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 cursor-pointer transition-colors"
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
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-full text-xs font-bold bg-amber-600 text-white hover:bg-amber-700 disabled:opacity-50 cursor-pointer transition-colors"
                >
                  <Pause className="w-3.5 h-3.5" />
                  <span>Pause Tracking</span>
                </button>
                <button
                  type="button"
                  disabled={trackingBusy}
                  onClick={() => handleTrackingAction('stop')}
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-full text-xs font-bold bg-red-600 text-white hover:bg-red-700 disabled:opacity-50 cursor-pointer transition-colors"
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
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-full text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 cursor-pointer transition-colors"
                >
                  <Play className="w-3.5 h-3.5" />
                  <span>Resume Tracking</span>
                </button>
                <button
                  type="button"
                  disabled={trackingBusy}
                  onClick={() => handleTrackingAction('stop')}
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-full text-xs font-bold bg-red-600 text-white hover:bg-red-700 disabled:opacity-50 cursor-pointer transition-colors"
                >
                  <Square className="w-3.5 h-3.5" />
                  <span>Stop Tracking</span>
                </button>
              </>
            )}
          </div>
        )}

        {hasCoords ? (
          <div ref={mapContainerRef} className="w-full h-64 rounded-xl border border-slate-200 z-0" />
        ) : (
          <div className="p-5 rounded-xl border border-dashed border-slate-300 bg-slate-50 text-center text-xs text-slate-500 space-y-1">
            <MapPin className="w-5 h-5 text-[#0F766E] mx-auto" />
            <p className="font-semibold text-slate-700">
              {trackingStatus === 'Live Tracking'
                ? 'Waiting for live GPS coordinates...'
                : 'Save transport details and click Start Tracking to capture live GPS location.'}
            </p>
          </div>
        )}
      </div>
    </div>
  );
}
