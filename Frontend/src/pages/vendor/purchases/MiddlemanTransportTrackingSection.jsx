import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import {
  Truck,
  MapPin,
  Phone,
  Clock,
  CheckCircle2,
  AlertCircle,
  Navigation,
  PackageCheck,
} from 'lucide-react';
import { toast } from 'sonner';
import api from '../../../API/Config';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';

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

export default function MiddlemanTransportTrackingSection({ purchase }) {
  const purchaseId = purchase?.id || purchase?.rawId;
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const [remarks, setRemarks] = useState('');
  const [confirming, setConfirming] = useState(false);

  const mapContainerRef = useRef(null);
  const mapRef = useRef(null);
  const truckMarkerRef = useRef(null);
  const routeLineRef = useRef(null);

  useEffect(() => {
    if (!purchaseId) return;
    let cancelled = false;

    const load = async (initial = false) => {
      if (initial) setLoading(true);
      try {
        const res = await api.get(`/api/v1/vendor/purchases/${encodeURIComponent(purchaseId)}/transport-tracking`);
        if (cancelled) return;
        setData(res?.data?.data ?? null);
        setError(null);
      } catch (err) {
        if (!cancelled) {
          setError(err?.response?.data?.message || 'Unable to load transport details.');
        }
      } finally {
        if (!cancelled && initial) setLoading(false);
      }
    };

    load(true);
    const timer = setInterval(() => load(false), 10000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [purchaseId]);

  const transport = data?.transport ?? null;
  const points = Array.isArray(data?.points) ? data.points : [];

  useEffect(() => {
    if (!mapContainerRef.current || !transport?.lastLatitude || !transport?.lastLongitude) return;
    const lat = Number(transport.lastLatitude);
    const lng = Number(transport.lastLongitude);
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
  }, [transport?.lastLatitude, transport?.lastLongitude, points]);

  useEffect(() => {
    return () => {
      if (mapRef.current) {
        mapRef.current.remove();
        mapRef.current = null;
        truckMarkerRef.current = null;
        routeLineRef.current = null;
      }
    };
  }, []);

  const handleConfirmReceipt = async () => {
    if (!purchaseId || confirming) return;
    setConfirming(true);
    try {
      const res = await api.post(
        `/api/v1/vendor/purchases/${encodeURIComponent(purchaseId)}/confirm-receipt`,
        { remarks: remarks.trim() || null }
      );
      const updated = res?.data?.data;
      setData((prev) =>
        prev
          ? {
              ...prev,
              transport: {
                ...prev.transport,
                shipmentStatus: updated?.shipmentStatus || 'Delivered',
                trackingStatus: updated?.trackingStatus || 'Delivered',
                deliveredAt: updated?.deliveredAt || new Date().toISOString(),
                receivingRemarks: updated?.receivingRemarks ?? remarks.trim(),
              },
            }
          : prev
      );
      toast.success(res?.data?.message || 'Goods receipt confirmed.');
    } catch (err) {
      toast.error(err?.response?.data?.message || 'Failed to confirm goods receipt.');
    } finally {
      setConfirming(false);
    }
  };

  if (loading) {
    return (
      <div className="p-4 rounded-xl border border-brand-border bg-brand-background text-xs text-brand-secondary">
        Loading transport &amp; live tracking details...
      </div>
    );
  }

  if (error) {
    return (
      <div className="p-4 rounded-xl border border-rose-200 bg-rose-50 text-xs text-rose-700 flex items-center gap-2">
        <AlertCircle className="w-4 h-4 shrink-0" />
        <span>{error}</span>
      </div>
    );
  }

  if (!transport) {
    return (
      <div className="p-4 rounded-xl border border-brand-border bg-brand-background text-xs text-brand-secondary flex items-center gap-2">
        <Truck className="w-4 h-4 text-brand-primary shrink-0" />
        <span>Transport details have not been added by the Middleman yet.</span>
      </div>
    );
  }

  const hasCoords = Boolean(transport.lastLatitude && transport.lastLongitude);

  return (
    <div className="space-y-4">
      {/* Transport Details (Read-Only) */}
      <div className="p-4 rounded-xl border border-brand-border bg-brand-background space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h4 className="text-xs font-bold uppercase tracking-wider text-brand-primary flex items-center gap-1.5">
            <Truck className="w-4 h-4" />
            <span>Transport Details</span>
          </h4>
          <span className="px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#CCFBF1] text-[#0F766E]">
            {transport.shipmentStatus}
          </span>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-2.5 text-xs">
          <div>
            <span className="text-brand-secondary block">Transporter / Company</span>
            <strong className="text-brand-text">{transport.transporterName}</strong>
          </div>
          <div>
            <span className="text-brand-secondary block">Vehicle Number</span>
            <strong className="font-mono text-brand-text">{transport.vehicleNumber}</strong>
          </div>
          <div>
            <span className="text-brand-secondary block">LR / Consignment No</span>
            <strong className="font-mono text-brand-text">{transport.lrNumber}</strong>
          </div>
          <div>
            <span className="text-brand-secondary block">Driver Name</span>
            <strong className="text-brand-text">{transport.driverName}</strong>
          </div>
          <div>
            <span className="text-brand-secondary block">Driver Contact</span>
            <strong className="font-mono text-brand-text inline-flex items-center gap-1">
              <Phone className="w-3 h-3 text-brand-primary" />
              {transport.driverContact}
            </strong>
          </div>
          <div>
            <span className="text-brand-secondary block">Transport Charges</span>
            <strong className="text-brand-text">{formatCurrency(transport.transportCharges || 0)}</strong>
          </div>
          <div>
            <span className="text-brand-secondary block">Dispatch Date</span>
            <strong className="text-brand-text">{formatDate(transport.dispatchDate)}</strong>
          </div>
          <div>
            <span className="text-brand-secondary block">Expected Delivery Date</span>
            <strong className="text-brand-text">{formatDate(transport.expectedDeliveryDate)}</strong>
          </div>
          {transport.notes && (
            <div className="sm:col-span-2 lg:col-span-3">
              <span className="text-brand-secondary block">Additional Notes</span>
              <span className="text-brand-text">{transport.notes}</span>
            </div>
          )}
        </div>
      </div>

      {/* Live Vehicle Tracking */}
      <div className="p-4 rounded-xl border border-brand-border bg-white space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h4 className="text-xs font-bold uppercase tracking-wider text-brand-primary flex items-center gap-1.5">
            <Navigation className="w-4 h-4" />
            <span>Live Vehicle Tracking</span>
          </h4>
          <div className="flex items-center gap-3 text-[11px]">
            <span className="px-2 py-0.5 rounded-full font-semibold bg-teal-50 text-[#0F766E] border border-teal-200">
              {transport.trackingStatus}
            </span>
            <span className="text-brand-secondary inline-flex items-center gap-1">
              <Clock className="w-3 h-3" />
              Updated: {formatTs(transport.lastLocationAt)}
            </span>
          </div>
        </div>

        {hasCoords ? (
          <div ref={mapContainerRef} className="w-full h-64 rounded-xl border border-brand-border z-0" />
        ) : (
          <div className="p-6 rounded-xl border border-dashed border-brand-border bg-brand-background text-center text-xs text-brand-secondary space-y-1">
            <MapPin className="w-5 h-5 text-brand-primary mx-auto" />
            <p className="font-semibold text-brand-text">
              {transport.trackingStatus === 'Live Tracking'
                ? 'Waiting for live GPS coordinates from the vehicle...'
                : `Status: ${transport.trackingStatus}. No GPS coordinates recorded yet.`}
            </p>
          </div>
        )}
      </div>

      {/* Goods Receiving */}
      <div className="p-4 rounded-xl border border-brand-border bg-brand-background space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h4 className="text-xs font-bold uppercase tracking-wider text-brand-primary flex items-center gap-1.5">
            <PackageCheck className="w-4 h-4" />
            <span>Goods Receiving</span>
          </h4>
          <span className="text-xs font-semibold text-brand-text">
            Delivery Status: <strong>{transport.shipmentStatus}</strong>
          </span>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 text-xs">
          <div>
            <span className="text-brand-secondary block">Expected Delivery Date</span>
            <strong className="text-brand-text">{formatDate(transport.expectedDeliveryDate)}</strong>
          </div>
          <div>
            <span className="text-brand-secondary block">Actual Delivery Date</span>
            <strong className="text-brand-text">
              {transport.deliveredAt ? formatTs(transport.deliveredAt) : 'Pending'}
            </strong>
          </div>
        </div>

        {transport.shipmentStatus === 'Delivered' ? (
          <div className="p-2.5 rounded-lg bg-emerald-50 border border-emerald-200 text-emerald-700 text-xs font-semibold flex items-center gap-2">
            <CheckCircle2 className="w-4 h-4 shrink-0" />
            <span>
              Goods receipt confirmed.
              {transport.receivingRemarks ? ` Remarks: ${transport.receivingRemarks}` : ''}
            </span>
          </div>
        ) : transport.shipmentStatus === 'Dispatched' ? (
          <div className="flex flex-col sm:flex-row items-stretch sm:items-center gap-2 pt-1">
            <input
              type="text"
              value={remarks}
              onChange={(e) => setRemarks(e.target.value)}
              placeholder="Optional receiving remarks..."
              className="flex-1 px-3 py-2 rounded-lg border border-brand-border bg-white text-xs"
            />
            <button
              type="button"
              disabled={confirming}
              onClick={handleConfirmReceipt}
              className="inline-flex items-center justify-center gap-1.5 px-4 py-2 rounded-lg text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 cursor-pointer"
            >
              <CheckCircle2 className="w-4 h-4" />
              <span>{confirming ? 'Confirming...' : 'Confirm Goods Received'}</span>
            </button>
          </div>
        ) : (
          <p className="text-xs text-brand-secondary">
            Goods receipt can be confirmed once the Middleman marks the shipment as Dispatched.
          </p>
        )}
      </div>
    </div>
  );
}
