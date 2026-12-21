import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { Truck, MapPin, Phone, Clock, AlertCircle, Navigation, PackageCheck, CheckCircle2 } from 'lucide-react';
import { toast } from 'sonner';
import * as signalR from '@microsoft/signalr';
import api, { API_BASE_URL, getStoredAuthToken } from '../../../API/Config';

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

export default function LiveVehicleTrackingSection({ order, isOpen }) {
  const [tracking, setTracking] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const [remarks, setRemarks] = useState('');
  const [confirming, setConfirming] = useState(false);
  const [connState, setConnState] = useState('Disconnected');
  const mapContainerRef = useRef(null);
  const mapRef = useRef(null);
  const truckMarkerRef = useRef(null);
  const routeLineRef = useRef(null);

  const orderId = order?.rawId || order?.id;
  const txnCode = order?.transactionCode || order?.transactionId || '';

  useEffect(() => {
    if (!isOpen || !orderId) return;

    let cancelled = false;
    const loadTracking = async (initial = false) => {
      if (initial) setLoading(true);
      try {
        const qs = txnCode ? `?txn=${encodeURIComponent(txnCode)}` : '';
        const res = await api.get(`/api/v1/customer/orders/${encodeURIComponent(orderId)}/live-tracking${qs}`);
        if (cancelled) return;
        const data = res?.data?.data ?? res?.data ?? null;
        setTracking(data);
        setError(null);
      } catch (err) {
        if (!cancelled) {
          setError(err?.response?.data?.message || err?.message || 'Unable to load live tracking.');
        }
      } finally {
        if (!cancelled && initial) setLoading(false);
      }
    };

    loadTracking(true);
    const timer = setInterval(() => loadTracking(false), 10000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [isOpen, orderId]);

  useEffect(() => {
    const numericOrderId = tracking?.orderId;
    if (!isOpen || !numericOrderId) return;

    const token = getStoredAuthToken('Customer');
    if (!token) return;

    let disposed = false;
    setConnState('Connecting');
    const hubUrl = `${API_BASE_URL || ''}/hubs/order-tracking`;
    const connection = new signalR.HubConnectionBuilder()
      .withUrl(hubUrl, { accessTokenFactory: () => getStoredAuthToken('Customer') || '' })
      .withAutomaticReconnect()
      .build();

    connection.on('LocationUpdated', (evt) => {
      if (disposed || !evt) return;
      setTracking((prev) =>
        prev
          ? {
              ...prev,
              lastLatitude: evt.latitude,
              lastLongitude: evt.longitude,
              lastLocationAt: evt.updatedAtUtc || new Date().toISOString(),
              trackingStatus: 'Live Tracking',
            }
          : prev
      );
    });

    connection.on('TrackingStatusChanged', (evt) => {
      if (disposed || !evt) return;
      setTracking((prev) =>
        prev ? { ...prev, trackingStatus: evt.trackingStatus } : prev
      );
    });

    connection.onreconnecting(() => !disposed && setConnState('Connecting'));
    connection.onreconnected(() => {
      if (disposed) return;
      setConnState('Live');
      connection.invoke('JoinOrderTracking', Number(numericOrderId)).catch(() => {});
    });
    connection.onclose(() => !disposed && setConnState('Disconnected'));

    connection
      .start()
      .then(() => {
        if (disposed) return;
        setConnState('Live');
        return connection.invoke('JoinOrderTracking', Number(numericOrderId));
      })
      .catch(() => {
        if (!disposed) setConnState('Disconnected');
      });

    return () => {
      disposed = true;
      connection.invoke('LeaveOrderTracking', Number(numericOrderId)).catch(() => {});
      connection.stop().catch(() => {});
    };
  }, [isOpen, tracking?.orderId]);

  useEffect(() => {
    if (!mapContainerRef.current || !tracking?.lastLatitude || !tracking?.lastLongitude) return;

    const lat = Number(tracking.lastLatitude);
    const lng = Number(tracking.lastLongitude);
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
      const from = truckMarkerRef.current.getLatLng();
      if (from.lat !== lat || from.lng !== lng) {
        const start = performance.now();
        const duration = 600;
        const animate = (now) => {
          const t = Math.min(1, (now - start) / duration);
          truckMarkerRef.current?.setLatLng([
            from.lat + (lat - from.lat) * t,
            from.lng + (lng - from.lng) * t,
          ]);
          if (t < 1) requestAnimationFrame(animate);
        };
        requestAnimationFrame(animate);
      }
    }
    truckMarkerRef.current.bindPopup(
      `<strong>${tracking.vehicleNumber || 'Delivery Vehicle'}</strong><br/>${tracking.trackingStatus}`
    );

    const pts = Array.isArray(tracking.routePoints)
      ? tracking.routePoints
          .map((p) => [Number(p.latitude), Number(p.longitude)])
          .filter(([a, b]) => Number.isFinite(a) && Number.isFinite(b))
      : [];

    if (pts.length > 1) {
      if (!routeLineRef.current) {
        routeLineRef.current = L.polyline(pts, { color: '#0F766E', weight: 4, opacity: 0.85 }).addTo(mapRef.current);
      } else {
        routeLineRef.current.setLatLngs(pts);
      }
    }
  }, [tracking]);

  useEffect(() => {
    return () => {
      if (mapRef.current) {
        mapRef.current.remove();
        mapRef.current = null;
        truckMarkerRef.current = null;
        routeLineRef.current = null;
      }
    };
  }, [isOpen]);

  if (!isOpen || !order) return null;

  const statusText = tracking?.trackingStatus || 'Tracking Not Started';
  const hasCoords = tracking?.lastLatitude != null && tracking?.lastLongitude != null;
  const hasTransport = Boolean(tracking?.vehicleNumber || tracking?.transporterName);

  const handleConfirmReceipt = async () => {
    if (!orderId || confirming) return;
    setConfirming(true);
    try {
      const qs = txnCode ? `?txn=${encodeURIComponent(txnCode)}` : '';
      const res = await api.post(
        `/api/v1/customer/orders/${encodeURIComponent(orderId)}/confirm-receipt${qs}`,
        { remarks: remarks.trim() || null }
      );
      const updated = res?.data?.data;
      setTracking((prev) =>
        prev
          ? {
              ...prev,
              shipmentStatus: updated?.shipmentStatus || 'Delivered',
              trackingStatus: updated?.trackingStatus || 'Delivered',
              deliveredAt: updated?.deliveredAt || new Date().toISOString(),
              receivingRemarks: updated?.receivingRemarks ?? (remarks.trim() || null),
            }
          : prev
      );
      toast.success(res?.data?.message || 'Goods receipt confirmed successfully.');
    } catch (err) {
      toast.error(err?.response?.data?.message || 'Failed to confirm goods receipt.');
    } finally {
      setConfirming(false);
    }
  };

  return (
    <div className="bg-[#F5FAF8] border border-[#CCFBF1] rounded-xl p-4 space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <div className="w-8 h-8 rounded-lg bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
            <Navigation className="w-4 h-4" />
          </div>
          <div>
            <h4 className="text-sm font-semibold text-slate-900">Live Vehicle Tracking</h4>
            <p className="text-[11px] text-slate-500">Real-time vehicle location and shipment status</p>
          </div>
        </div>
        <span className="px-2.5 py-1 rounded-full text-xs font-semibold bg-[#CCFBF1] text-[#0F766E]">
          {statusText}
        </span>
      </div>

      {error && (
        <div className="flex items-center gap-2 rounded-lg px-3 py-2 text-xs bg-red-50 border border-red-200 text-red-700">
          <AlertCircle className="w-4 h-4 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {loading ? (
        <div className="text-xs text-slate-500 py-4 text-center">Loading live vehicle tracking...</div>
      ) : !hasTransport ? (
        <div className="rounded-xl border border-dashed border-[#14B8A6]/40 bg-white p-4 text-center text-xs text-slate-500">
          Transport &amp; dispatch details have not been added by the seller yet.
        </div>
      ) : (
        <>
          {hasCoords ? (
            <div className="space-y-1.5">
              <div ref={mapContainerRef} className="w-full h-64 rounded-xl border border-[#CCFBF1] z-0" />
              <div className="flex flex-wrap items-center justify-between text-[11px] text-slate-500">
                <span>
                  Coordinates: {Number(tracking.lastLatitude).toFixed(5)}, {Number(tracking.lastLongitude).toFixed(5)}
                  {tracking.isStale ? ' (Last known location — not live)' : ''}
                </span>
                <span className="inline-flex items-center gap-1">
                  <Clock className="w-3 h-3" />
                  Last Updated: {formatTs(tracking.lastLocationAt)}
                </span>
              </div>
            </div>
          ) : (
            <div className="rounded-xl border border-dashed border-[#14B8A6]/40 bg-white p-4 text-center text-xs text-slate-500">
              {statusText === 'Tracking Not Started'
                ? 'Live GPS tracking has not been started by the vendor yet.'
                : 'Waiting for first GPS location update from the delivery vehicle.'}
            </div>
          )}

          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-2.5 text-xs">
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">Vehicle / Lorry Number</div>
              <div className="font-semibold text-slate-900 flex items-center gap-1 mt-0.5">
                <Truck className="w-3.5 h-3.5 text-[#0F766E]" />
                {tracking?.vehicleNumber || '—'}
              </div>
            </div>
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">Transporter</div>
              <div className="font-semibold text-slate-900 mt-0.5">{tracking?.transporterName || '—'}</div>
            </div>
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">Driver</div>
              <div className="font-semibold text-slate-900 mt-0.5 flex items-center justify-between gap-2">
                <span>{tracking?.driverName || '—'}</span>
                {tracking?.driverContact && (
                  <a
                    href={`tel:${tracking.driverContact}`}
                    className="inline-flex items-center gap-1 text-[#0F766E] hover:underline text-[11px]"
                  >
                    <Phone className="w-3 h-3" />
                    {tracking.driverContact}
                  </a>
                )}
              </div>
            </div>
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">LR / Consignment No.</div>
              <div className="font-semibold text-slate-900 mt-0.5">{tracking?.lrNumber || '—'}</div>
            </div>
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">Dispatch / Expected Delivery</div>
              <div className="font-semibold text-slate-900 mt-0.5">
                {tracking?.dispatchDate || '—'} → {tracking?.expectedDeliveryDate || '—'}
              </div>
            </div>
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">Current Shipment Status</div>
              <div className="font-semibold text-[#0F766E] mt-0.5">{tracking?.shipmentStatus || '—'}</div>
            </div>
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">Transport Charges</div>
              <div className="font-semibold text-slate-900 mt-0.5">
                {tracking?.transportCharges != null ? `₹${Number(tracking.transportCharges).toLocaleString('en-IN')}` : '—'}
              </div>
            </div>
            <div className="bg-white rounded-lg border border-slate-200 p-2.5">
              <div className="text-[10px] text-slate-500">Delivery Address</div>
              <div className="font-semibold text-slate-900 mt-0.5 flex items-start gap-1">
                <MapPin className="w-3.5 h-3.5 text-[#0F766E] shrink-0 mt-0.5" />
                <span className="line-clamp-2">{tracking?.deliveryAddress || order?.deliveryAddress || '—'}</span>
              </div>
            </div>
            {tracking?.notes && (
              <div className="bg-white rounded-lg border border-slate-200 p-2.5 sm:col-span-2 lg:col-span-3">
                <div className="text-[10px] text-slate-500">Additional Notes</div>
                <div className="font-medium text-slate-800 mt-0.5">{tracking.notes}</div>
              </div>
            )}
          </div>

          {tracking?.shipmentStatus === 'Dispatched' && (
            <div className="pt-2 border-t border-[#CCFBF1] space-y-2">
              <label className="block text-xs font-semibold text-slate-800">
                Receiving Remarks (Optional)
              </label>
              <div className="flex flex-col sm:flex-row gap-2">
                <input
                  type="text"
                  value={remarks}
                  onChange={(e) => setRemarks(e.target.value)}
                  placeholder="e.g. Received in good condition"
                  className="flex-1 px-3 py-2 rounded-xl border border-slate-200 bg-white text-xs"
                />
                <button
                  type="button"
                  disabled={confirming}
                  onClick={handleConfirmReceipt}
                  className="inline-flex items-center justify-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 cursor-pointer"
                >
                  <PackageCheck className="w-4 h-4" />
                  <span>{confirming ? 'Confirming...' : 'Confirm Goods Receipt'}</span>
                </button>
              </div>
            </div>
          )}

          {tracking?.shipmentStatus === 'Delivered' && (
            <div className="p-3 rounded-xl bg-emerald-50 border border-emerald-200 text-xs text-emerald-800 flex items-start gap-2">
              <CheckCircle2 className="w-4 h-4 shrink-0 mt-0.5" />
              <div>
                <div className="font-bold">Delivered on {formatTs(tracking?.deliveredAt)}</div>
                {tracking?.receivingRemarks && (
                  <div className="mt-0.5">Remarks: {tracking.receivingRemarks}</div>
                )}
              </div>
            </div>
          )}
        </>
      )}
    </div>
  );
}
