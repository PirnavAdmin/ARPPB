import React, { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import {
  Truck,
  Phone,
  Clock,
  CheckCircle2,
  AlertCircle,
  Navigation,
  PackageCheck,
} from 'lucide-react';
import { toast } from 'sonner';
import api from '../../../../API/Config';
import Endpoints from '../../../../API/Endpoints';
import { formatINR, formatDate } from '../../../../utils/middleman/formatters';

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

export const FarmerTransportTrackingSection = ({ purchase }) => {
  const purchaseKey = purchase?.purchaseId || purchase?.id;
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
    if (!purchaseKey) return;
    let cancelled = false;

    const load = async (initial = false) => {
      if (initial) setLoading(true);
      try {
        const res = await api.get(Endpoints.MiddlemanPurchases.transportTracking(purchaseKey));
        if (cancelled) return;
        setData(res?.data?.data ?? null);
        setError(null);
      } catch (err) {
        if (!cancelled) {
          setError(err?.response?.data?.message || 'Unable to load farmer transport details.');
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
  }, [purchaseKey]);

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
    if (!purchaseKey || confirming) return;
    setConfirming(true);
    try {
      const res = await api.post(
        Endpoints.MiddlemanPurchases.confirmReceipt(purchaseKey),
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
                receivingRemarks: updated?.receivingRemarks ?? (remarks.trim() || null),
              },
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

  if (loading) {
    return (
      <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F5FAF8] text-xs text-[#64748B]">
        Loading farmer transport &amp; live tracking details...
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
      <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F5FAF8] text-xs text-[#64748B] flex items-center gap-2">
        <Truck className="w-4 h-4 text-[#0F766E] shrink-0" />
        <span>Transport details have not been added by the Farmer yet.</span>
      </div>
    );
  }

  const hasCoords = Boolean(transport.lastLatitude && transport.lastLongitude);

  return (
    <div className="space-y-3">
      {/* Transport Details */}
      <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F5FAF8] space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E] flex items-center gap-1.5">
            <Truck className="w-4 h-4" />
            <span>Farmer Transport &amp; Dispatch Details</span>
          </h4>
          <span className="px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#CCFBF1] text-[#0F766E]">
            {transport.shipmentStatus}
          </span>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-2.5 text-xs">
          <div>
            <span className="text-[#64748B] block text-[11px]">Transporter</span>
            <span className="font-semibold text-[#1F2937]">{transport.transporterName}</span>
          </div>
          <div>
            <span className="text-[#64748B] block text-[11px]">Vehicle Number</span>
            <span className="font-semibold text-[#1F2937] font-mono">{transport.vehicleNumber}</span>
          </div>
          <div>
            <span className="text-[#64748B] block text-[11px]">LR Number</span>
            <span className="font-semibold text-[#1F2937] font-mono">{transport.lrNumber}</span>
          </div>
          <div>
            <span className="text-[#64748B] block text-[11px]">Driver</span>
            <span className="font-semibold text-[#1F2937]">{transport.driverName}</span>
          </div>
          <div>
            <span className="text-[#64748B] block text-[11px]">Driver Contact</span>
            <a
              href={`tel:${transport.driverContact}`}
              className="font-semibold text-[#0F766E] inline-flex items-center gap-1 hover:underline"
            >
              <Phone className="w-3 h-3" />
              <span>{transport.driverContact}</span>
            </a>
          </div>
          <div>
            <span className="text-[#64748B] block text-[11px]">Dispatch / Expected Delivery</span>
            <span className="font-semibold text-[#1F2937]">
              {formatDate(transport.dispatchDate)} → {formatDate(transport.expectedDeliveryDate)}
            </span>
          </div>
          <div>
            <span className="text-[#64748B] block text-[11px]">Transport Charges</span>
            <span className="font-semibold text-[#1F2937]">{formatINR(transport.transportCharges)}</span>
          </div>
          {transport.notes && (
            <div className="sm:col-span-2">
              <span className="text-[#64748B] block text-[11px]">Notes</span>
              <span className="text-[#1F2937]">{transport.notes}</span>
            </div>
          )}
        </div>
      </div>

      {/* Live Vehicle Tracking */}
      <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F5FAF8] space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E] flex items-center gap-1.5">
            <Navigation className="w-4 h-4" />
            <span>Live Vehicle Tracking</span>
          </h4>
          <span className="px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-white border border-[#CCFBF1] text-[#0F766E]">
            {transport.trackingStatus || 'Tracking Not Started'}
          </span>
        </div>

        {hasCoords ? (
          <>
            <div
              ref={mapContainerRef}
              className="w-full h-56 rounded-xl border border-[#E2E8F0] overflow-hidden z-0"
            />
            <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] text-[#64748B]">
              <span>
                Coordinates: <strong className="text-[#1F2937]">{Number(transport.lastLatitude).toFixed(5)}, {Number(transport.lastLongitude).toFixed(5)}</strong>
              </span>
              <span className="inline-flex items-center gap-1">
                <Clock className="w-3 h-3" />
                Last Updated: <strong className="text-[#1F2937]">{formatTs(transport.lastLocationAt)}</strong>
              </span>
            </div>
          </>
        ) : (
          <div className="p-3 rounded-lg bg-white border border-[#E2E8F0] text-xs text-[#64748B]">
            Waiting for live GPS updates from the farmer&apos;s vehicle.
          </div>
        )}

        {transport.shipmentStatus === 'Dispatched' && (
          <div className="pt-2 border-t border-[#E2E8F0] space-y-2">
            <label className="block text-xs font-semibold text-[#1F2937]">
              Receiving Remarks (Optional)
            </label>
            <div className="flex flex-col sm:flex-row gap-2">
              <input
                type="text"
                value={remarks}
                onChange={(e) => setRemarks(e.target.value)}
                placeholder="e.g. Received in good condition, weight verified"
                className="flex-1 px-3 py-2 rounded-xl border border-[#E2E8F0] bg-white text-xs"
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

        {transport.shipmentStatus === 'Delivered' && (
          <div className="p-3 rounded-xl bg-emerald-50 border border-emerald-200 text-xs text-emerald-800 flex items-start gap-2">
            <CheckCircle2 className="w-4 h-4 shrink-0 mt-0.5" />
            <div>
              <div className="font-bold">Delivered on {formatTs(transport.deliveredAt)}</div>
              {transport.receivingRemarks && (
                <div className="mt-0.5">Remarks: {transport.receivingRemarks}</div>
              )}
            </div>
          </div>
        )}
      </div>
    </div>
  );
};

export default FarmerTransportTrackingSection;
