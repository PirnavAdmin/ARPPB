import { useCallback, useEffect, useMemo, useState } from 'react';
import { Truck, MapPin, Phone, Clock, AlertCircle, Navigation, PackageCheck, CheckCircle2 } from 'lucide-react';
import { toast } from 'sonner';
import * as signalR from '@microsoft/signalr';
import api, { API_BASE_URL, getStoredAuthToken } from '../../../API/Config';
import LiveTrackingMap, { getValidLatLng } from '../../../components/tracking/LiveTrackingMap';

function formatDuration(seconds) {
  if (!Number.isFinite(seconds) || seconds <= 0) return '—';
  const mins = Math.round(seconds / 60);
  if (mins < 60) return `${mins} min`;
  const hrs = Math.floor(mins / 60);
  const rem = mins % 60;
  return rem > 0 ? `${hrs}h ${rem}m` : `${hrs}h`;
}

function formatEtaTime(seconds, estimatedArrivalTime = null) {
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

export default function LiveVehicleTrackingSection({ order, isOpen }) {
  const [tracking, setTracking] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const [remarks, setRemarks] = useState('');
  const [confirming, setConfirming] = useState(false);
  const [connState, setConnState] = useState('Disconnected');
  const [routeMetrics, setRouteMetrics] = useState({
    distanceKm: null,
    durationSec: null,
    trafficDelayMinutes: null,
    estimatedArrivalTime: null,
    isTrafficAware: false,
    routingProvider: null,
    status: 'idle',
  });

  const handleRouteMetricsChange = useCallback((nextMetrics) => {
    setRouteMetrics(nextMetrics);
  }, []);

  const orderId = order?.rawId || order?.id;
  const txnCode = order?.transactionCode || order?.transactionId || '';
  const isTerminalOrder = [
    tracking?.shipmentStatus,
    tracking?.trackingStatus,
    order?.orderStatus,
  ].some((s) => ['Delivered', 'Completed', 'Cancelled'].includes(s));

  const rawStatus = tracking?.trackingStatus || 'Tracking Not Started';
  const statusText =
    isTerminalOrder && [tracking?.shipmentStatus, tracking?.trackingStatus, order?.orderStatus].some((s) => ['Delivered', 'Completed'].includes(s))
      ? 'Tracking Completed'
      : rawStatus === 'Cancelled'
      ? 'Tracking Cancelled'
      : rawStatus;

  const vehiclePos = useMemo(
    () => getValidLatLng(tracking?.lastLatitude, tracking?.lastLongitude),
    [tracking?.lastLatitude, tracking?.lastLongitude]
  );
  const destPos = useMemo(
    () => getValidLatLng(tracking?.deliveryLatitude, tracking?.deliveryLongitude),
    [tracking?.deliveryLatitude, tracking?.deliveryLongitude]
  );
  const hasCoords = vehiclePos !== null;
  const hasDestCoords = destPos !== null;
  const hasTransport = Boolean(tracking?.vehicleNumber || tracking?.transporterName);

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
          setError(err?.response?.data?.message || 'Unable to load live tracking. Please try again.');
        }
      } finally {
        if (!cancelled && initial) setLoading(false);
      }
    };

    loadTracking(true);
    if (connState === 'Live' || isTerminalOrder) {
      return () => {
        cancelled = true;
      };
    }
    const timer = setInterval(() => loadTracking(false), 10000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [isOpen, orderId, txnCode, connState, isTerminalOrder]);

  useEffect(() => {
    const numericOrderId = tracking?.orderId;
    if (!isOpen || !numericOrderId || isTerminalOrder) {
      setConnState('Disconnected');
      return;
    }

    const token = getStoredAuthToken('Customer');
    if (!token) return;

    const isMiddlemanOrder = tracking?.orderSource === 'Middleman';
    const joinMethod = isMiddlemanOrder ? 'JoinMiddlemanCustomerOrderTracking' : 'JoinOrderTracking';
    const leaveMethod = isMiddlemanOrder ? 'LeaveMiddlemanCustomerOrderTracking' : 'LeaveOrderTracking';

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

    connection.on('EtaUpdated', (evt) => {
      if (disposed || !evt) return;
      if (Number.isFinite(evt.remainingDistanceKm) && Number.isFinite(evt.estimatedDurationSec)) {
        setRouteMetrics({
          distanceKm: Number(evt.remainingDistanceKm),
          durationSec: Number(evt.estimatedDurationSec),
          trafficDelayMinutes: evt.trafficDelayMinutes ?? null,
          estimatedArrivalTime: evt.estimatedArrivalTime ?? null,
          isTrafficAware: Boolean(evt.isTrafficAware),
          routingProvider: evt.routingProvider || null,
          status: 'ok',
        });
      }
    });

    connection.onreconnecting(() => !disposed && setConnState('Connecting'));
    connection.onreconnected(() => {
      if (disposed) return;
      setConnState('Live');
      connection.invoke(joinMethod, Number(numericOrderId)).catch(() => {});
    });
    connection.onclose(() => !disposed && setConnState('Disconnected'));

    connection
      .start()
      .then(() => {
        if (disposed) return;
        setConnState('Live');
        return connection.invoke(joinMethod, Number(numericOrderId));
      })
      .catch(() => {
        if (!disposed) setConnState('Disconnected');
      });

    return () => {
      disposed = true;
      connection.invoke(leaveMethod, Number(numericOrderId)).catch(() => {});
      connection.stop().catch(() => {});
    };
  }, [isOpen, tracking?.orderId, tracking?.orderSource, isTerminalOrder]);

  if (!isOpen || !order) return null;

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
        <div className="flex items-center gap-2">
          {!isTerminalOrder && statusText !== 'Tracking Not Started' && (
            <span className={`px-2 py-0.5 rounded-full text-[11px] font-semibold ${
              connState === 'Live'
                ? 'bg-emerald-100 text-emerald-700'
                : connState === 'Connecting'
                ? 'bg-amber-100 text-amber-700'
                : 'bg-slate-200 text-slate-600'
            }`}>
              {connState}
            </span>
          )}
          <span className="px-2.5 py-1 rounded-full text-xs font-semibold bg-[#CCFBF1] text-[#0F766E]">
            {statusText}
          </span>
        </div>
      </div>

      {error && (
        <div className="flex items-center justify-between gap-2 rounded-lg px-3 py-2 text-xs bg-red-50 border border-red-200 text-red-700">
          <div className="flex items-center gap-2">
            <AlertCircle className="w-4 h-4 shrink-0" />
            <span>{error}</span>
          </div>
          <button
            type="button"
            onClick={() => {
              setError(null);
              setLoading(true);
              const qs = txnCode ? `?txn=${encodeURIComponent(txnCode)}` : '';
              api
                .get(`/api/v1/customer/orders/${encodeURIComponent(orderId)}/live-tracking${qs}`)
                .then((res) => {
                  setTracking(res?.data?.data ?? res?.data ?? null);
                  setError(null);
                })
                .catch(() => setError('Unable to load live tracking. Please try again.'))
                .finally(() => setLoading(false));
            }}
            className="px-2.5 py-1 rounded bg-white border border-red-200 text-red-700 font-semibold hover:bg-red-100 cursor-pointer shrink-0"
          >
            Retry
          </button>
        </div>
      )}

      {loading ? (
        <div className="text-xs text-slate-500 py-4 text-center">Loading live vehicle tracking...</div>
      ) : error ? null : !hasTransport ? (
        <div className="rounded-xl border border-dashed border-[#14B8A6]/40 bg-white p-4 text-center text-xs text-slate-500">
          Transport &amp; dispatch details have not been added by the seller yet.
        </div>
      ) : (
        <>
          {hasCoords || hasDestCoords ? (
            <div className="space-y-2">
              {routeMetrics.status === 'ok' ? (
                <div className="grid grid-cols-2 sm:grid-cols-6 gap-2 bg-white border border-[#CCFBF1] rounded-lg px-3 py-2 text-xs">
                  <div>
                    <span className="text-[10px] text-slate-500 block">Delivery Status</span>
                    <span className="font-semibold text-[#0F766E]">{tracking?.shipmentStatus || statusText}</span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">Remaining Distance</span>
                    <span className="font-semibold text-slate-900">
                      {routeMetrics.distanceKm != null ? `${routeMetrics.distanceKm} km` : '—'}
                    </span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">
                      {routeMetrics.isTrafficAware ? 'Live Traffic ETA' : 'Approximate ETA'}
                    </span>
                    <span className="font-semibold text-[#0F766E]">{formatDuration(routeMetrics.durationSec)}</span>
                  </div>
                  <div>
                    <span className="text-[10px] text-slate-500 block">Expected Arrival</span>
                    <span className="font-semibold text-slate-900">
                      {formatEtaTime(routeMetrics.durationSec, routeMetrics.estimatedArrivalTime)}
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
                    <span className={`font-semibold ${connState === 'Live' && !tracking?.isStale ? 'text-emerald-600' : 'text-slate-600'}`}>
                      {connState === 'Live' && !tracking?.isStale ? 'Live' : connState}
                    </span>
                  </div>
                </div>
              ) : (
                <div className="flex items-center justify-between bg-white border border-[#CCFBF1] rounded-lg px-3 py-2 text-xs">
                  <span className="text-[11px] text-slate-500">
                    {hasDestCoords ? 'Route Status' : 'Destination'}
                  </span>
                  <span className="font-semibold text-[#0F766E]">
                    {hasDestCoords ? (hasCoords ? 'Route unavailable' : 'Waiting for vehicle GPS') : 'Destination unavailable'}
                  </span>
                </div>
              )}
              <LiveTrackingMap
                orderId={tracking?.orderId || null}
                routeEndpoint={
                  tracking?.orderId
                    ? `/api/v1/customer/orders/${encodeURIComponent(tracking.orderId)}/tracking/route${
                        tracking?.orderSource === 'Middleman'
                          ? `?source=middleman${txnCode ? `&txn=${encodeURIComponent(txnCode)}` : ''}`
                          : ''
                      }`
                    : null
                }
                vehiclePosition={vehiclePos}
                destinationPosition={destPos}
                routePoints={tracking?.routePoints || []}
                vehicleLabel={tracking?.vehicleNumber || 'Delivery Partner'}
                destinationLabel={tracking?.deliveryAddress || order?.deliveryAddress || 'Your Delivery Location'}
                vehicleTooltip="Delivery Partner"
                destinationTooltip="Your Delivery Location"
                trackingStatus={statusText}
                heightClass="h-64"
                onRouteMetricsChange={handleRouteMetricsChange}
              />
              <div className="flex flex-wrap items-center justify-between text-[11px] text-slate-500">
                <span>
                  {!hasCoords
                    ? 'Showing saved delivery destination'
                    : tracking?.isStale
                    ? 'Last known location (not live)'
                    : 'Live vehicle position'}
                </span>
                <span className="inline-flex items-center gap-1">
                  <Clock className="w-3 h-3" />
                  Last Updated: {formatTs(tracking?.lastLocationAt)}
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
