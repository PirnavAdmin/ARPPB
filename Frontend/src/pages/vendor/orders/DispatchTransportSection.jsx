import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Truck, CheckCircle2, Clock, AlertCircle, Save, Send, PackageCheck, Navigation, Pause, Play, Square } from 'lucide-react';
import LiveTrackingMap, { getValidLatLng } from '../../../components/tracking/LiveTrackingMap';
import {
  fetchVendorOrderDispatch,
  saveVendorOrderDispatch,
  updateVendorOrderDispatchStatus,
  isAcceptedVendorOrder,
  startVendorOrderTracking,
  pauseVendorOrderTracking,
  resumeVendorOrderTracking,
  stopVendorOrderTracking,
  pushVendorOrderTrackingLocation,
} from '../../../services/vendorOrdersService';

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

const STAGES = [
  { key: 'Order Accepted', label: 'Order Accepted' },
  { key: 'Transport Details Added', label: 'Transport Details Added' },
  { key: 'Dispatched', label: 'Dispatched' },
  { key: 'Delivered', label: 'Delivered' },
];

function formatTimestamp(ts) {
  if (!ts) return null;
  const d = new Date(ts);
  if (Number.isNaN(d.getTime())) return null;
  return d.toLocaleString('en-IN', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export default function DispatchTransportSection({ order }) {
  const isEligible = isAcceptedVendorOrder(order);
  const [dispatch, setDispatch] = useState(null);
  const [form, setForm] = useState(EMPTY_FORM);
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [updatingStatus, setUpdatingStatus] = useState(false);
  const [errors, setErrors] = useState({});
  const [feedback, setFeedback] = useState(null);
  const [trackingState, setTrackingState] = useState(null);
  const [trackingBusy, setTrackingBusy] = useState(false);
  const [gpsError, setGpsError] = useState(null);
  const [localGpsPos, setLocalGpsPos] = useState(null);
  const [gpsAccuracy, setGpsAccuracy] = useState(null);
  const [lastGpsAt, setLastGpsAt] = useState(null);
  const [gpsStatus, setGpsStatus] = useState('Idle');
  const [syncStatus, setSyncStatus] = useState('Idle');
  const [localRoutePoints, setLocalRoutePoints] = useState([]);
  const [routeMetrics, setRouteMetrics] = useState({
    distanceKm: null,
    durationSec: null,
    trafficDelayMinutes: null,
    estimatedArrivalTime: null,
    isTrafficAware: false,
    routingProvider: null,
    status: 'idle',
  });
  const watchIdRef = useRef(null);
  const lastPushRef = useRef(0);
  const sessionIdRef = useRef(null);

  const handleRouteMetricsChange = useCallback((nextMetrics) => {
    setRouteMetrics(nextMetrics);
  }, []);

  useEffect(() => {
    setTrackingState(null);
    setLocalGpsPos(null);
    setGpsAccuracy(null);
    setLastGpsAt(null);
    setGpsStatus('Idle');
    setSyncStatus('Idle');
    setLocalRoutePoints([]);
    setRouteMetrics({
      distanceKm: null,
      durationSec: null,
      trafficDelayMinutes: null,
      estimatedArrivalTime: null,
      isTrafficAware: false,
      routingProvider: null,
      status: 'idle',
    });
    setGpsError(null);
    lastPushRef.current = 0;
    sessionIdRef.current = null;

    if (!order || !isEligible) {
      setDispatch(null);
      setForm(EMPTY_FORM);
      setErrors({});
      setFeedback(null);
      return;
    }

    let cancelled = false;
    setLoading(true);
    setFeedback(null);
    setErrors({});

    fetchVendorOrderDispatch(order)
      .then((data) => {
        if (cancelled) return;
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
            transportCharges: data.transportCharges != null ? String(data.transportCharges) : '',
            notes: data.notes || '',
          });
        } else {
          setForm(EMPTY_FORM);
        }
      })
      .catch((err) => {
        if (!cancelled) {
          setFeedback({ type: 'error', text: err?.message || 'Failed to load dispatch details.' });
        }
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });

    return () => {
      cancelled = true;
    };
  }, [order?.id, isEligible]);

  const validate = () => {
    const next = {};
    if (!form.transporterName.trim()) next.transporterName = 'Transporter / Company Name is required.';
    if (!form.vehicleNumber.trim() || form.vehicleNumber.trim().length < 4) {
      next.vehicleNumber = 'Valid Lorry / Vehicle Number is required.';
    }
    if (!form.driverName.trim()) next.driverName = 'Driver Name is required.';
    const digits = form.driverContact.replace(/\D/g, '');
    if (digits.length < 10 || digits.length > 15) {
      next.driverContact = 'Enter a valid 10-digit Driver Contact Number.';
    }
    if (!form.lrNumber.trim()) next.lrNumber = 'LR / Consignment Number is required.';
    if (!form.dispatchDate) next.dispatchDate = 'Dispatch Date is required.';
    if (!form.expectedDeliveryDate) next.expectedDeliveryDate = 'Expected Delivery Date is required.';
    if (form.dispatchDate && form.expectedDeliveryDate && form.expectedDeliveryDate < form.dispatchDate) {
      next.expectedDeliveryDate = 'Expected Delivery Date cannot be earlier than Dispatch Date.';
    }
    const charges = Number(form.transportCharges === '' ? 0 : form.transportCharges);
    if (Number.isNaN(charges) || charges < 0) {
      next.transportCharges = 'Transport Charges must be 0 or greater.';
    }
    setErrors(next);
    return Object.keys(next).length === 0;
  };

  const handleSave = async (e) => {
    e.preventDefault();
    if (saving || updatingStatus) return;
    setFeedback(null);
    if (!validate()) return;

    setSaving(true);
    try {
      const saved = await saveVendorOrderDispatch(order, {
        transporterName: form.transporterName.trim(),
        vehicleNumber: form.vehicleNumber.trim().toUpperCase(),
        driverName: form.driverName.trim(),
        driverContact: form.driverContact.trim(),
        lrNumber: form.lrNumber.trim(),
        dispatchDate: form.dispatchDate,
        expectedDeliveryDate: form.expectedDeliveryDate,
        transportCharges: Number(form.transportCharges === '' ? 0 : form.transportCharges),
        notes: form.notes.trim() || null,
      });
      setDispatch((prev) => (prev ? { ...prev, ...saved } : saved));
      setFeedback({ type: 'success', text: 'Transport details saved successfully.' });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.message || 'Failed to save transport details.' });
    } finally {
      setSaving(false);
    }
  };

  const handleStatusChange = async (targetStatus) => {
    if (saving || updatingStatus || !dispatch) return;
    const confirmed = window.confirm(
      `Are you sure you want to mark order ${order.orderId || order.id} as ${targetStatus}?`
    );
    if (!confirmed) return;

    setUpdatingStatus(true);
    setFeedback(null);
    try {
      const updated = await updateVendorOrderDispatchStatus(order, targetStatus);
      setDispatch((prev) => (prev ? { ...prev, ...updated } : updated));
      setFeedback({ type: 'success', text: `Order marked as ${targetStatus}.` });
    } catch (err) {
      setFeedback({ type: 'error', text: err?.message || `Failed to mark order as ${targetStatus}.` });
    } finally {
      setUpdatingStatus(false);
    }
  };

  const currentStage = dispatch?.shipmentStatus || 'Order Accepted';
  const stageIndex = STAGES.findIndex((s) => s.key === currentStage);
  const canDispatch = Boolean(dispatch) && currentStage === 'Transport Details Added';
  const canDeliver = Boolean(dispatch) && currentStage === 'Dispatched';

  const activeSessionId = trackingState?.trackingSessionId || dispatch?.trackingSessionId || null;

  useEffect(() => {
    sessionIdRef.current = activeSessionId;
  }, [activeSessionId]);

  const effectiveTrackingStatus =
    currentStage === 'Delivered'
      ? 'Tracking Completed'
      : trackingState?.trackingStatus || dispatch?.trackingStatus || 'Tracking Not Started';

  useEffect(() => {
    if (effectiveTrackingStatus !== 'Live Tracking' || !order || currentStage === 'Delivered') {
      if (watchIdRef.current !== null && navigator.geolocation) {
        navigator.geolocation.clearWatch(watchIdRef.current);
        watchIdRef.current = null;
      }
      if (effectiveTrackingStatus === 'Paused') {
        setGpsStatus('Paused');
      } else if (effectiveTrackingStatus === 'Tracking Completed' || effectiveTrackingStatus === 'Tracking Stopped') {
        setGpsStatus('Stopped');
      }
      return;
    }

    if (!navigator.geolocation) {
      setGpsError('Browser GPS is not supported on this device.');
      setGpsStatus('Unavailable');
      return;
    }

    if (watchIdRef.current !== null) {
      navigator.geolocation.clearWatch(watchIdRef.current);
      watchIdRef.current = null;
    }

    setGpsError(null);
    setGpsStatus('Acquiring GPS...');
    watchIdRef.current = navigator.geolocation.watchPosition(
      async (pos) => {
        const lat = Number(pos.coords.latitude.toFixed(7));
        const lng = Number(pos.coords.longitude.toFixed(7));
        const validPos = getValidLatLng(lat, lng);
        if (!validPos) return;

        setLocalGpsPos(validPos);
        setGpsAccuracy(Number.isFinite(pos.coords.accuracy) ? Math.round(pos.coords.accuracy) : null);
        setLastGpsAt(new Date().toISOString());
        setGpsStatus('Active');
        setGpsError(null);
        setLocalRoutePoints((prev) => {
          const last = prev[prev.length - 1];
          if (last && last.latitude === validPos[0] && last.longitude === validPos[1]) return prev;
          return [...prev.slice(-499), { latitude: validPos[0], longitude: validPos[1] }];
        });

        const now = Date.now();
        if (now - lastPushRef.current < 10000) return;
        const currentSessionId = sessionIdRef.current;
        if (!currentSessionId) return;

        lastPushRef.current = now;
        setSyncStatus('Syncing...');
        try {
          const updated = await pushVendorOrderTrackingLocation(order, {
            sessionId: currentSessionId,
            latitude: validPos[0],
            longitude: validPos[1],
          });
          setTrackingState(updated);
          setSyncStatus('Synced');
          setGpsError(null);
        } catch (err) {
          setSyncStatus('Sync Failed');
          setGpsError(err?.message || 'Failed to send GPS update.');
        }
      },
      (err) => {
        if (err.code === 1) {
          setGpsStatus('Permission Denied');
          setGpsError('Location permission denied. Please allow GPS access on the vehicle device.');
        } else if (err.code === 2) {
          setGpsStatus('Unavailable');
          setGpsError('Location temporarily unavailable.');
        } else {
          setGpsStatus('Timeout');
          setGpsError('GPS signal timed out. Retrying...');
        }
      },
      { enableHighAccuracy: true, maximumAge: 5000, timeout: 15000 }
    );

    return () => {
      if (watchIdRef.current !== null && navigator.geolocation) {
        navigator.geolocation.clearWatch(watchIdRef.current);
        watchIdRef.current = null;
      }
    };
  }, [effectiveTrackingStatus, activeSessionId, order?.id, currentStage]);

  const handleTrackingAction = async (actionFn) => {
    if (trackingBusy) return;
    setTrackingBusy(true);
    setGpsError(null);
    try {
      const updated = await actionFn(order);
      if (actionFn === startVendorOrderTracking || actionFn === resumeVendorOrderTracking) {
        lastPushRef.current = 0;
      }
      setTrackingState(updated);
    } catch (err) {
      setGpsError(err?.message || 'Failed to update tracking status.');
    } finally {
      setTrackingBusy(false);
    }
  };

  const backendPos = useMemo(
    () =>
      getValidLatLng(trackingState?.lastLatitude, trackingState?.lastLongitude) ||
      getValidLatLng(dispatch?.lastLatitude, dispatch?.lastLongitude),
    [
      trackingState?.lastLatitude,
      trackingState?.lastLongitude,
      dispatch?.lastLatitude,
      dispatch?.lastLongitude,
    ]
  );

  const vehiclePos = localGpsPos || backendPos;

  const directDestPos = useMemo(
    () =>
      getValidLatLng(trackingState?.deliveryLatitude, trackingState?.deliveryLongitude) ||
      getValidLatLng(dispatch?.deliveryLatitude, dispatch?.deliveryLongitude) ||
      getValidLatLng(order?.deliveryLatitude, order?.deliveryLongitude),
    [
      trackingState?.deliveryLatitude,
      trackingState?.deliveryLongitude,
      dispatch?.deliveryLatitude,
      dispatch?.deliveryLongitude,
      order?.deliveryLatitude,
      order?.deliveryLongitude,
    ]
  );

  const [geocodedDestPos, setGeocodedDestPos] = useState(null);

  useEffect(() => {
    if (directDestPos) {
      setGeocodedDestPos(null);
      return;
    }
    const addr = String(order?.deliveryAddress || '').trim();
    if (!addr) {
      setGeocodedDestPos(null);
      return;
    }

    let cancelled = false;
    const geocodeQuery = async (q) => {
      const res = await fetch(
        `https://nominatim.openstreetmap.org/search?format=json&limit=1&q=${encodeURIComponent(q)}`
      );
      if (!res.ok) return null;
      const list = await res.json();
      if (Array.isArray(list) && list.length > 0) {
        const lat = Number(list[0].lat);
        const lng = Number(list[0].lon);
        if (Number.isFinite(lat) && Number.isFinite(lng)) return { lat, lng };
      }
      return null;
    };

    (async () => {
      try {
        let found = await geocodeQuery(addr);
        const pinMatch = addr.match(/\b(\d{6})\b/);
        if (!found && addr.includes(',')) {
          const parts = addr
            .split(',')
            .map((p) => p.trim())
            .filter(Boolean);
          if (parts.length >= 2) {
            const tail = parts.slice(-3).join(', ');
            found = await geocodeQuery(tail);
          }
        }
        if (!found && pinMatch) {
          found = await geocodeQuery(`${pinMatch[1]}, India`);
        }
        if (!found && order?.district && order?.state) {
          found = await geocodeQuery(`${order.district}, ${order.state}, India`);
        }
        if (!cancelled && found) {
          setGeocodedDestPos(found);
        }
      } catch {
        // Non-fatal geocoding fallback
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [directDestPos, order?.deliveryAddress]);

  const destPos = directDestPos || geocodedDestPos;

  const routePts = useMemo(
    () =>
      localRoutePoints.length > 0
        ? localRoutePoints
        : trackingState?.routePoints || dispatch?.routePoints || [],
    [localRoutePoints, trackingState?.routePoints, dispatch?.routePoints]
  );

  const formatDuration = (seconds) => {
    if (!Number.isFinite(seconds) || seconds <= 0) return '—';
    const mins = Math.round(seconds / 60);
    if (mins < 60) return `${mins} min`;
    const hrs = Math.floor(mins / 60);
    const rem = mins % 60;
    return rem > 0 ? `${hrs}h ${rem}m` : `${hrs}h`;
  };

  const formatEtaTime = (seconds, estimatedArrivalTime = null) => {
    if (estimatedArrivalTime) {
      const parsed = new Date(estimatedArrivalTime);
      if (!Number.isNaN(parsed.getTime())) {
        return parsed.toLocaleTimeString('en-IN', {
          hour: '2-digit',
          minute: '2-digit',
          timeZone: 'Asia/Kolkata',
        });
      }
    }
    if (!Number.isFinite(seconds) || seconds <= 0) return '—';
    const eta = new Date(Date.now() + seconds * 1000);
    return eta.toLocaleTimeString('en-IN', {
      hour: '2-digit',
      minute: '2-digit',
      timeZone: 'Asia/Kolkata',
    });
  };

  const stageTimestamp = (key) => {
    if (key === 'Order Accepted') return formatTimestamp(order.orderDate);
    if (key === 'Transport Details Added') return formatTimestamp(dispatch?.detailsSavedAt);
    if (key === 'Dispatched') return formatTimestamp(dispatch?.dispatchedAt);
    if (key === 'Delivered') return formatTimestamp(dispatch?.deliveredAt);
    return null;
  };

  const inputClass = (field) =>
    `w-full rounded-lg border px-3 py-2 text-xs text-slate-900 bg-white focus:outline-none focus:ring-2 focus:ring-[#14B8A6]/30 ${
      errors[field] ? 'border-red-400 focus:border-red-500' : 'border-slate-200 focus:border-[#0F766E]'
    }`;

  if (!isEligible) return null;

  return (
    <div className="bg-[#F5FAF8] border border-[#CCFBF1] rounded-xl p-4 space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <div className="w-8 h-8 rounded-lg bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
            <Truck className="w-4 h-4" />
          </div>
          <div>
            <h4 className="text-sm font-semibold text-slate-900">Dispatch &amp; Transport Details</h4>
            <p className="text-[11px] text-slate-500">
              Manage lorry, driver, LR details and track shipment progress for this order
            </p>
          </div>
        </div>
        <span className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full text-xs font-semibold bg-[#CCFBF1] text-[#0F766E]">
          {currentStage}
        </span>
      </div>

      {/* 4-Stage Shipment Progress */}
      <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
        {STAGES.map((stage, idx) => {
          const completed = idx <= stageIndex;
          const ts = stageTimestamp(stage.key);
          return (
            <div
              key={stage.key}
              className={`rounded-lg border p-2.5 text-xs ${
                completed
                  ? 'bg-white border-[#14B8A6] text-slate-900'
                  : 'bg-slate-50/70 border-slate-200 text-slate-400'
              }`}
            >
              <div className="flex items-center gap-1.5 font-semibold">
                {completed ? (
                  <CheckCircle2 className="w-3.5 h-3.5 text-[#0F766E] shrink-0" />
                ) : (
                  <Clock className="w-3.5 h-3.5 text-slate-400 shrink-0" />
                )}
                <span className="truncate">{stage.label}</span>
              </div>
              {ts && <p className="mt-1 text-[10px] text-slate-500 truncate">{ts}</p>}
            </div>
          );
        })}
      </div>

      {feedback && (
        <div
          className={`flex items-center gap-2 rounded-lg px-3 py-2 text-xs border ${
            feedback.type === 'success'
              ? 'bg-emerald-50 border-emerald-200 text-emerald-800'
              : 'bg-red-50 border-red-200 text-red-700'
          }`}
        >
          <AlertCircle className="w-4 h-4 shrink-0" />
          <span>{feedback.text}</span>
        </div>
      )}

      {loading ? (
        <div className="text-xs text-slate-500 py-4 text-center">Loading transport details...</div>
      ) : (
        <form onSubmit={handleSave} className="space-y-3">
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3">
            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">
                Transporter / Company Name *
              </label>
              <input
                type="text"
                value={form.transporterName}
                onChange={(e) => setForm((p) => ({ ...p, transporterName: e.target.value }))}
                placeholder="e.g. Sri Sai Logistics"
                className={inputClass('transporterName')}
              />
              {errors.transporterName && <p className="text-[10px] text-red-600 mt-0.5">{errors.transporterName}</p>}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">
                Lorry / Vehicle Number *
              </label>
              <input
                type="text"
                value={form.vehicleNumber}
                onChange={(e) => setForm((p) => ({ ...p, vehicleNumber: e.target.value }))}
                placeholder="e.g. AP09AB1234"
                className={inputClass('vehicleNumber')}
              />
              {errors.vehicleNumber && <p className="text-[10px] text-red-600 mt-0.5">{errors.vehicleNumber}</p>}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">Driver Name *</label>
              <input
                type="text"
                value={form.driverName}
                onChange={(e) => setForm((p) => ({ ...p, driverName: e.target.value }))}
                placeholder="Driver full name"
                className={inputClass('driverName')}
              />
              {errors.driverName && <p className="text-[10px] text-red-600 mt-0.5">{errors.driverName}</p>}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">
                Driver Contact Number *
              </label>
              <input
                type="tel"
                value={form.driverContact}
                onChange={(e) => setForm((p) => ({ ...p, driverContact: e.target.value }))}
                placeholder="10-digit mobile number"
                className={inputClass('driverContact')}
              />
              {errors.driverContact && <p className="text-[10px] text-red-600 mt-0.5">{errors.driverContact}</p>}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">
                LR / Consignment Number *
              </label>
              <input
                type="text"
                value={form.lrNumber}
                onChange={(e) => setForm((p) => ({ ...p, lrNumber: e.target.value }))}
                placeholder="e.g. LR-2026-0041"
                className={inputClass('lrNumber')}
              />
              {errors.lrNumber && <p className="text-[10px] text-red-600 mt-0.5">{errors.lrNumber}</p>}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">Dispatch Date *</label>
              <input
                type="date"
                value={form.dispatchDate}
                onChange={(e) => setForm((p) => ({ ...p, dispatchDate: e.target.value }))}
                className={inputClass('dispatchDate')}
              />
              {errors.dispatchDate && <p className="text-[10px] text-red-600 mt-0.5">{errors.dispatchDate}</p>}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">
                Expected Delivery Date *
              </label>
              <input
                type="date"
                value={form.expectedDeliveryDate}
                onChange={(e) => setForm((p) => ({ ...p, expectedDeliveryDate: e.target.value }))}
                className={inputClass('expectedDeliveryDate')}
              />
              {errors.expectedDeliveryDate && (
                <p className="text-[10px] text-red-600 mt-0.5">{errors.expectedDeliveryDate}</p>
              )}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">Transport Charges (₹)</label>
              <input
                type="number"
                min="0"
                step="0.01"
                value={form.transportCharges}
                onChange={(e) => setForm((p) => ({ ...p, transportCharges: e.target.value }))}
                placeholder="0.00"
                className={inputClass('transportCharges')}
              />
              {errors.transportCharges && (
                <p className="text-[10px] text-red-600 mt-0.5">{errors.transportCharges}</p>
              )}
            </div>

            <div>
              <label className="block text-[11px] font-medium text-slate-700 mb-1">Additional Notes</label>
              <input
                type="text"
                value={form.notes}
                onChange={(e) => setForm((p) => ({ ...p, notes: e.target.value }))}
                placeholder="Optional delivery instructions"
                className={inputClass('notes')}
              />
            </div>
          </div>

          <div className="flex flex-wrap items-center justify-end gap-2 pt-2 border-t border-[#CCFBF1]">
            <button
              type="submit"
              disabled={saving || updatingStatus}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-semibold bg-[#0F766E] hover:bg-[#0D655E] text-white disabled:opacity-50 cursor-pointer"
            >
              <Save className="w-3.5 h-3.5" />
              {saving ? 'Saving...' : 'Save Details'}
            </button>

            <button
              type="button"
              disabled={!canDispatch || saving || updatingStatus}
              onClick={() => handleStatusChange('Dispatched')}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-semibold bg-[#14B8A6] hover:bg-[#0F766E] text-white disabled:opacity-40 cursor-pointer"
              title={!dispatch ? 'Save transport details first' : ''}
            >
              <Send className="w-3.5 h-3.5" />
              {updatingStatus && canDispatch ? 'Updating...' : 'Mark as Dispatched'}
            </button>

            <button
              type="button"
              disabled={!canDeliver || saving || updatingStatus}
              onClick={() => handleStatusChange('Delivered')}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-semibold bg-emerald-600 hover:bg-emerald-700 text-white disabled:opacity-40 cursor-pointer"
              title={currentStage !== 'Dispatched' ? 'Mark as Dispatched first' : ''}
            >
              <PackageCheck className="w-3.5 h-3.5" />
              {updatingStatus && canDeliver ? 'Updating...' : 'Mark as Delivered'}
            </button>
          </div>
        </form>
      )}

      {dispatch && (
        <div className="pt-3 border-t border-[#CCFBF1] space-y-2.5">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="flex items-center gap-2">
              <Navigation className="w-4 h-4 text-[#0F766E]" />
              <span className="text-xs font-semibold text-slate-900">Live Vehicle Tracking</span>
              <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold bg-[#CCFBF1] text-[#0F766E]">
                {gpsError && effectiveTrackingStatus === 'Live Tracking'
                  ? 'Location Temporarily Unavailable'
                  : effectiveTrackingStatus}
              </span>
            </div>
            {(trackingState?.lastLocationAt || dispatch?.lastLocationAt) && (
              <span className="text-[11px] text-slate-500">
                Last GPS: {formatTimestamp(trackingState?.lastLocationAt || dispatch?.lastLocationAt)}
              </span>
            )}
          </div>

          {gpsError && (
            <div className="flex items-center gap-2 rounded-lg px-3 py-2 text-xs bg-amber-50 border border-amber-200 text-amber-800">
              <AlertCircle className="w-4 h-4 shrink-0" />
              <span>{gpsError}</span>
            </div>
          )}

          {currentStage !== 'Delivered' && (
            <div className="flex flex-wrap items-center gap-2">
              {(effectiveTrackingStatus === 'Tracking Not Started' || effectiveTrackingStatus === 'Tracking Stopped') && (
                <button
                  type="button"
                  disabled={trackingBusy}
                  onClick={() => handleTrackingAction(startVendorOrderTracking)}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-[#0F766E] hover:bg-[#0D655E] text-white disabled:opacity-50 cursor-pointer"
                >
                  <Navigation className="w-3.5 h-3.5" />
                  Start Live Tracking
                </button>
              )}

              {effectiveTrackingStatus === 'Live Tracking' && (
                <button
                  type="button"
                  disabled={trackingBusy}
                  onClick={() => handleTrackingAction(pauseVendorOrderTracking)}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-amber-600 hover:bg-amber-700 text-white disabled:opacity-50 cursor-pointer"
                >
                  <Pause className="w-3.5 h-3.5" />
                  Pause Tracking
                </button>
              )}

              {effectiveTrackingStatus === 'Paused' && (
                <button
                  type="button"
                  disabled={trackingBusy}
                  onClick={() => handleTrackingAction(resumeVendorOrderTracking)}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-[#14B8A6] hover:bg-[#0F766E] text-white disabled:opacity-50 cursor-pointer"
                >
                  <Play className="w-3.5 h-3.5" />
                  Resume Tracking
                </button>
              )}

              {(effectiveTrackingStatus === 'Live Tracking' || effectiveTrackingStatus === 'Paused') && (
                <button
                  type="button"
                  disabled={trackingBusy}
                  onClick={() => handleTrackingAction(stopVendorOrderTracking)}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-red-600 hover:bg-red-700 text-white disabled:opacity-50 cursor-pointer"
                >
                  <Square className="w-3.5 h-3.5" />
                  Stop Tracking
                </button>
              )}
            </div>
          )}

          {(() => {
            if (import.meta.env.DEV) {
              console.debug('[VendorTracking] Coordinate availability:', {
                orderId: order?.id,
                hasVehiclePos: Boolean(vehiclePos),
                hasDestPos: Boolean(destPos),
                hasDispatchDest: Boolean(getValidLatLng(dispatch?.deliveryLatitude, dispatch?.deliveryLongitude)),
                hasTrackingDest: Boolean(getValidLatLng(trackingState?.deliveryLatitude, trackingState?.deliveryLongitude)),
                hasOrderDest: Boolean(getValidLatLng(order?.deliveryLatitude, order?.deliveryLongitude)),
                routeStatus: routeMetrics.status,
                routingProvider: routeMetrics.routingProvider || null,
              });
            }

            return (
              <div className="space-y-2.5 pt-1">
                <div className="bg-white border border-[#CCFBF1] rounded-lg px-3 py-2 text-xs">
                  <span className="text-[10px] text-slate-500 block">Customer Delivery Location</span>
                  <span className="font-semibold text-slate-900">
                    {dispatch?.deliveryAddress || order?.deliveryAddress || 'Customer address unavailable'}
                  </span>
                  {!destPos && (
                    <span className="text-[10px] text-amber-700 block mt-0.5">
                      Customer delivery coordinates are unavailable for this order.
                    </span>
                  )}
                </div>
                <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-2 bg-[#F5FAF8] border border-[#CCFBF1] rounded-lg px-3 py-2 text-xs">
                  <div>
                    <span className="text-[10px] text-slate-500 block">GPS Status</span>
                    <span className="font-semibold text-[#0F766E]">{gpsStatus}</span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">GPS Accuracy</span>
                    <span className="font-semibold text-slate-900">
                      {gpsAccuracy != null ? `±${gpsAccuracy} m` : '—'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">Remaining Distance</span>
                    <span className="font-semibold text-[#0F766E]">
                      {routeMetrics.status === 'ok' && routeMetrics.distanceKm != null
                        ? `${routeMetrics.distanceKm} km`
                        : 'Route unavailable'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">
                      {routeMetrics.isTrafficAware ? 'Live Traffic ETA' : 'Approximate ETA'}
                    </span>
                    <span className="font-semibold text-slate-900">
                      {routeMetrics.status === 'ok'
                        ? formatDuration(routeMetrics.durationSec)
                        : 'Route unavailable'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">Expected Arrival</span>
                    <span className="font-semibold text-slate-900">
                      {routeMetrics.status === 'ok'
                        ? formatEtaTime(routeMetrics.durationSec, routeMetrics.estimatedArrivalTime)
                        : '—'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">Traffic Delay / Sync</span>
                    <span className="font-semibold text-slate-900">
                      {routeMetrics.isTrafficAware && routeMetrics.trafficDelayMinutes > 0
                        ? `+${routeMetrics.trafficDelayMinutes} min (${syncStatus})`
                        : syncStatus}
                    </span>
                  </div>
                </div>

                <LiveTrackingMap
                  orderId={order?.rawId || order?.id}
                  vehiclePosition={vehiclePos}
                  destinationPosition={destPos}
                  routePoints={routePts}
                  vehicleLabel={form.vehicleNumber || dispatch?.vehicleNumber || 'Delivery Vehicle'}
                  destinationLabel={dispatch?.deliveryAddress || order?.deliveryAddress || 'Customer Address'}
                  trackingStatus={effectiveTrackingStatus}
                  heightClass="h-[350px]"
                  onRouteMetricsChange={handleRouteMetricsChange}
                />
              </div>
            );
          })()}
        </div>
      )}
    </div>
  );
}
