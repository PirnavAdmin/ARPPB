import { useEffect, useState } from 'react';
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
import * as signalR from '@microsoft/signalr';
import api, { API_BASE_URL, getStoredAuthToken } from '../../../API/Config';
import LiveTrackingMap, { getValidLatLng, haversineKm } from '../../../components/tracking/LiveTrackingMap';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';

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
  const [connState, setConnState] = useState('Disconnected');
  const [routeMetrics, setRouteMetrics] = useState({ distanceKm: null, durationSec: null, trafficDelayMinutes: null, isTrafficAware: false, status: 'idle' });
  const [geocodedDestPos, setGeocodedDestPos] = useState(null);
  const [fallbackDestLabel, setFallbackDestLabel] = useState('');

  const directDestPos = getValidLatLng(data?.deliveryLatitude, data?.deliveryLongitude);
  const deliveryAddr = String(data?.deliveryAddress || '').trim();

  useEffect(() => {
    if (directDestPos) {
      setGeocodedDestPos(null);
      setFallbackDestLabel('');
      return;
    }

    let cancelled = false;
    const geocodeQuery = async (q) => {
      if (!q) return null;
      const res = await fetch(
        `https://nominatim.openstreetmap.org/search?format=json&limit=1&q=${encodeURIComponent(q)}`
      );
      if (!res.ok) return null;
      const list = await res.json();
      if (Array.isArray(list) && list.length > 0) {
        const lat = Number(list[0].lat);
        const lng = Number(list[0].lon);
        if (Number.isFinite(lat) && Number.isFinite(lng)) return [lat, lng];
      }
      return null;
    };

    (async () => {
      try {
        let addrToGeocode = deliveryAddr;
        let vendorDistrict = '';
        let vendorState = '';
        let vendorPin = '';

        if (!addrToGeocode) {
          try {
            const profRes = await api.get('/api/v1/vendor/profile');
            const prof = profRes?.data?.data ?? profRes?.data ?? null;
            const profPos = getValidLatLng(prof?.latitude, prof?.longitude);
            const profAddr = [prof?.businessAddress, prof?.district, prof?.state, prof?.pinCode]
              .map((s) => String(s || '').trim())
              .filter(Boolean)
              .join(', ');
            if (!cancelled && profAddr) setFallbackDestLabel(profAddr);
            if (profPos) {
              if (!cancelled) setGeocodedDestPos(profPos);
              return;
            }
            addrToGeocode = profAddr;
            vendorDistrict = String(prof?.district || '').trim();
            vendorState = String(prof?.state || '').trim();
            vendorPin = String(prof?.pinCode || '').trim();
          } catch {
            // Non-fatal profile fallback
          }
        }

        if (!addrToGeocode) return;

        let found = await geocodeQuery(addrToGeocode);
        const pinMatch = addrToGeocode.match(/\b(\d{6})\b/);
        if (!found && addrToGeocode.includes(',')) {
          const parts = addrToGeocode
            .split(',')
            .map((p) => p.trim())
            .filter(Boolean);
          if (parts.length >= 2) {
            found = await geocodeQuery(parts.slice(-3).join(', '));
          }
        }
        if (!found && (vendorPin || pinMatch)) {
          found = await geocodeQuery(`${vendorPin || pinMatch[1]}, India`);
        }
        if (!found && vendorDistrict && vendorState) {
          found = await geocodeQuery(`${vendorDistrict}, ${vendorState}, India`);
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
  }, [directDestPos?.[0], directDestPos?.[1], deliveryAddr]);

  const transport = data?.transport ?? null;
  const points = Array.isArray(data?.points) ? data.points : [];
  const isTerminal = ['Delivered', 'Completed', 'Cancelled'].includes(transport?.shipmentStatus) ||
    ['Delivered', 'Cancelled'].includes(transport?.trackingStatus);

  useEffect(() => {
    if (!purchaseId) return;
    let cancelled = false;

    const load = async (initial = false) => {
      if (initial) setLoading(true);
      try {
        const res = await api.get(`/api/v1/vendor/purchases/${encodeURIComponent(purchaseId)}/transport-tracking?supplierCategory=Middleman`);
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
    if (connState === 'Live' || isTerminal) {
      return () => {
        cancelled = true;
      };
    }
    const timer = setInterval(() => load(false), 10000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [purchaseId, connState, isTerminal]);

  useEffect(() => {
    const numericPurchaseId = transport?.purchaseId;
    if (!numericPurchaseId || isTerminal) {
      setConnState('Disconnected');
      return;
    }

    const token = getStoredAuthToken('Vendor');
    if (!token) return;

    let disposed = false;
    setConnState('Connecting');
    const hubUrl = `${API_BASE_URL || ''}/hubs/order-tracking`;
    const connection = new signalR.HubConnectionBuilder()
      .withUrl(hubUrl, { accessTokenFactory: () => getStoredAuthToken('Vendor') || '' })
      .withAutomaticReconnect()
      .build();

    connection.on('LocationUpdated', (evt) => {
      if (disposed || !evt) return;
      setData((prev) => {
        if (!prev?.transport) return prev;
        const nextPts = Array.isArray(prev.points)
          ? [...prev.points.slice(-499), { latitude: evt.latitude, longitude: evt.longitude, recordedAt: evt.updatedAtUtc || new Date().toISOString() }]
          : [{ latitude: evt.latitude, longitude: evt.longitude, recordedAt: evt.updatedAtUtc || new Date().toISOString() }];
        return {
          ...prev,
          transport: {
            ...prev.transport,
            lastLatitude: evt.latitude,
            lastLongitude: evt.longitude,
            lastLocationAt: evt.updatedAtUtc || new Date().toISOString(),
            trackingStatus: 'Live Tracking',
          },
          points: nextPts,
        };
      });
    });

    connection.on('TrackingStatusChanged', (evt) => {
      if (disposed || !evt) return;
      setData((prev) =>
        prev?.transport
          ? { ...prev, transport: { ...prev.transport, trackingStatus: evt.trackingStatus } }
          : prev
      );
    });

    connection.onreconnecting(() => !disposed && setConnState('Connecting'));
    connection.onreconnected(() => {
      if (disposed) return;
      setConnState('Live');
      connection.invoke('JoinMiddlemanVendorOrderTracking', Number(numericPurchaseId)).catch(() => {});
    });
    connection.onclose(() => !disposed && setConnState('Disconnected'));

    connection
      .start()
      .then(() => {
        if (disposed) return;
        setConnState('Live');
        return connection.invoke('JoinMiddlemanVendorOrderTracking', Number(numericPurchaseId));
      })
      .catch(() => {
        if (!disposed) setConnState('Disconnected');
      });

    return () => {
      disposed = true;
      connection.invoke('LeaveMiddlemanVendorOrderTracking', Number(numericPurchaseId)).catch(() => {});
      connection.stop().catch(() => {});
    };
  }, [transport?.purchaseId, isTerminal]);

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
          <div className="flex items-center gap-2 text-[11px]">
            {!isTerminal && transport.trackingStatus !== 'Tracking Not Started' && (
              <span className={`px-2 py-0.5 rounded-full font-semibold ${
                connState === 'Live'
                  ? 'bg-emerald-100 text-emerald-700'
                  : connState === 'Connecting'
                    ? 'bg-amber-100 text-amber-700'
                    : 'bg-slate-200 text-slate-600'
              }`}>
                {connState}
              </span>
            )}
            <span className="px-2 py-0.5 rounded-full font-semibold bg-teal-50 text-[#0F766E] border border-teal-200">
              {transport.trackingStatus}
            </span>
            <span className="text-brand-secondary inline-flex items-center gap-1">
              <Clock className="w-3 h-3" />
              Updated: {formatTs(transport.lastLocationAt)}
            </span>
          </div>
        </div>

        {(() => {
          const vehiclePos = getValidLatLng(transport?.lastLatitude, transport?.lastLongitude);
          const destPos = directDestPos || geocodedDestPos;
          const straightKm = vehiclePos && destPos
            ? haversineKm(vehiclePos[0], vehiclePos[1], destPos[0], destPos[1])
            : null;

          if (!vehiclePos && !destPos) {
            return (
              <div className="p-6 rounded-xl border border-dashed border-brand-border bg-brand-background text-center text-xs text-brand-secondary space-y-1">
                <MapPin className="w-5 h-5 text-brand-primary mx-auto" />
                <p className="font-semibold text-brand-text">
                  {transport.trackingStatus === 'Live Tracking'
                    ? 'Waiting for live GPS coordinates from the vehicle...'
                    : `Status: ${transport.trackingStatus}. No GPS coordinates recorded yet.`}
                </p>
              </div>
            );
          }

          return (
            <div className="space-y-2.5">
              <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-2 bg-[#F5FAF8] border border-[#CCFBF1] rounded-lg px-3 py-2 text-xs">
                <div>
                  <span className="text-[10px] text-slate-500 block">Delivery Status</span>
                  <span className="font-semibold text-[#0F766E]">{transport?.shipmentStatus || transport?.trackingStatus}</span>
                </div>
                <div>
                  <span className="text-[10px] text-slate-500 block">Remaining Distance</span>
                  <span className="font-semibold text-slate-900">
                    {routeMetrics.status === 'ok' && routeMetrics.distanceKm != null
                      ? `${routeMetrics.distanceKm} km`
                      : straightKm != null
                        ? `~${straightKm} km`
                        : '—'}
                  </span>
                </div>
                <div>
                  <span className="text-[10px] text-slate-500 block">
                    {routeMetrics.isTrafficAware ? 'Live Traffic ETA' : 'Approximate ETA'}
                  </span>
                  <span className="font-semibold text-[#0F766E]">
                    {routeMetrics.status === 'ok' ? formatDuration(routeMetrics.durationSec) : '—'}
                  </span>
                </div>
                <div>
                  <span className="text-[10px] text-slate-500 block">Expected Arrival</span>
                  <span className="font-semibold text-slate-900">
                    {routeMetrics.status === 'ok' ? formatEtaTimeIst(routeMetrics.durationSec) : '—'}
                  </span>
                </div>
                <div>
                  <span className="text-[10px] text-slate-500 block">Traffic Delay</span>
                  <span className="font-semibold text-slate-900">
                    {routeMetrics.isTrafficAware && routeMetrics.trafficDelayMinutes > 0
                      ? `+${routeMetrics.trafficDelayMinutes} min`
                      : '—'}
                  </span>
                </div>
                <div>
                  <span className="text-[10px] text-slate-500 block">Tracking</span>
                  <span className={`font-semibold ${connState === 'Live' ? 'text-emerald-600' : 'text-slate-600'}`}>
                    {connState === 'Live' ? 'Live' : connState}
                  </span>
                </div>
              </div>

              <LiveTrackingMap
                routeEndpoint={`/api/v1/vendor/purchases/${encodeURIComponent(purchaseId)}/tracking/route?supplierCategory=Middleman`}
                vehiclePosition={vehiclePos}
                destinationPosition={destPos}
                routePoints={points}
                vehicleLabel={transport?.vehicleNumber || 'Delivery Partner'}
                destinationLabel={data?.deliveryAddress || fallbackDestLabel || 'Vendor Delivery Location'}
                vehicleTooltip="Delivery Partner"
                destinationTooltip="Your Delivery Location"
                trackingStatus={transport?.trackingStatus}
                heightClass="h-[320px]"
                onRouteMetricsChange={setRouteMetrics}
              />
            </div>
          );
        })()}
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
