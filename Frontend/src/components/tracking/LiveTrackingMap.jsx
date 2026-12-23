import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import api from '../../API/Config';

const TRUCK_ICON = L.divIcon({
  className: 'custom-truck-marker',
  html: `<div style="background:#0F766E;color:#fff;width:34px;height:34px;border-radius:9999px;display:flex;align-items:center;justify-content:center;border:3px solid #CCFBF1;box-shadow:0 2px 8px rgba(0,0,0,0.3);font-size:16px;">🚚</div>`,
  iconSize: [34, 34],
  iconAnchor: [17, 17],
});

const DEST_ICON = L.divIcon({
  className: 'custom-dest-marker',
  html: `<div style="background:#059669;color:#fff;width:32px;height:32px;border-radius:9999px;display:flex;align-items:center;justify-content:center;border:3px solid #D1FAE5;box-shadow:0 2px 8px rgba(0,0,0,0.3);font-size:15px;">🏠</div>`,
  iconSize: [32, 32],
  iconAnchor: [16, 16],
});

export function parseCoord(val) {
  if (val === null || val === undefined || val === '') return null;
  const n = Number(val);
  return Number.isFinite(n) ? n : null;
}

export function getValidLatLng(latRaw, lngRaw) {
  const lat = parseCoord(latRaw);
  const lng = parseCoord(lngRaw);
  if (lat === null || lng === null) return null;
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
  if (lat === 0 && lng === 0) return null;
  return [lat, lng];
}

export function haversineKm(lat1, lon1, lat2, lon2) {
  const toRad = (deg) => (deg * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) *
    Math.sin(dLon / 2) * Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return Number((R * c).toFixed(2));
}

function escapeHtml(text) {
  return String(text ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

const TOMTOM_REFRESH_MS = 300000;
const OSRM_REFRESH_MS = 30000;
const RETRY_BACKOFF_MS = 15000;

export default function LiveTrackingMap({
  orderId = null,
  routeEndpoint = null,
  vehiclePosition,
  destinationPosition,
  routePoints = [],
  vehicleLabel = 'Delivery Vehicle',
  destinationLabel = 'Customer Address',
  vehicleTooltip = 'Your Location',
  destinationTooltip = 'Customer Location',
  trackingStatus = '',
  heightClass = 'h-[350px]',
  onRouteMetricsChange,
}) {
  const mapContainerRef = useRef(null);
  const mapRef = useRef(null);
  const truckMarkerRef = useRef(null);
  const destMarkerRef = useRef(null);
  const routeLineRef = useRef(null);
  const roadRouteLineRef = useRef(null);
  const lastRouteSuccessAtRef = useRef(0);
  const lastRouteAttemptAtRef = useRef(0);
  const lastRoutedOriginRef = useRef(null);
  const lastRouteProviderRef = useRef(null);
  const inFlightRouteRef = useRef(false);
  const routeRequestSeqRef = useRef(0);
  const hasFittedBoundsRef = useRef(false);
  const lastMetricsKeyRef = useRef('');
  const onRouteMetricsChangeRef = useRef(onRouteMetricsChange);
  const [autoFollow, setAutoFollow] = useState(true);
  const autoFollowRef = useRef(true);

  const validVehicle = vehiclePosition ? getValidLatLng(vehiclePosition[0], vehiclePosition[1]) : null;
  const validDest = destinationPosition ? getValidLatLng(destinationPosition[0], destinationPosition[1]) : null;
  const vehicleLat = validVehicle ? validVehicle[0] : null;
  const vehicleLng = validVehicle ? validVehicle[1] : null;
  const destLat = validDest ? validDest[0] : null;
  const destLng = validDest ? validDest[1] : null;

  const resolvedRouteEndpoint =
    routeEndpoint ||
    (orderId ? `/api/v1/vendor/orders/${encodeURIComponent(orderId)}/tracking/route` : null);

  const validRoutePts = Array.isArray(routePoints)
    ? routePoints
        .map((p) => getValidLatLng(p?.latitude, p?.longitude))
        .filter(Boolean)
    : [];
  const routePointsKey =
    validRoutePts.length > 0
      ? `${validRoutePts.length}:${validRoutePts[0][0]},${validRoutePts[0][1]}:${validRoutePts[validRoutePts.length - 1][0]},${validRoutePts[validRoutePts.length - 1][1]}`
      : '';

  useEffect(() => {
    onRouteMetricsChangeRef.current = onRouteMetricsChange;
  }, [onRouteMetricsChange]);

  useEffect(() => {
    autoFollowRef.current = autoFollow;
  }, [autoFollow]);

  const emitMetrics = (metrics) => {
    const key = `${metrics.status}|${metrics.distanceKm ?? ''}|${metrics.durationSec ?? ''}|${metrics.trafficDelayMinutes ?? ''}|${Boolean(metrics.isTrafficAware)}|${metrics.routingProvider ?? ''}|${metrics.estimatedArrivalTime ?? ''}`;
    if (lastMetricsKeyRef.current === key) return;
    lastMetricsKeyRef.current = key;
    onRouteMetricsChangeRef.current?.(metrics);
  };

  useEffect(() => {
    if (!mapContainerRef.current) return;

    const initialCenter =
      vehicleLat !== null && vehicleLng !== null
        ? [vehicleLat, vehicleLng]
        : destLat !== null && destLng !== null
        ? [destLat, destLng]
        : [20.5937, 78.9629];
    const initialZoom =
      (vehicleLat !== null && vehicleLng !== null) || (destLat !== null && destLng !== null)
        ? 14
        : 5;

    if (!mapRef.current) {
      mapRef.current = L.map(mapContainerRef.current, { zoomControl: true }).setView(
        initialCenter,
        initialZoom
      );
      L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '&copy; OpenStreetMap contributors',
      }).addTo(mapRef.current);

      mapRef.current.on('dragstart', () => setAutoFollow(false));
      mapRef.current.on('zoomstart', () => setAutoFollow(false));

      requestAnimationFrame(() => mapRef.current?.invalidateSize());
      setTimeout(() => mapRef.current?.invalidateSize(), 300);
    }

    return () => {
      routeRequestSeqRef.current += 1;
      inFlightRouteRef.current = false;
      if (mapRef.current) {
        mapRef.current.remove();
        mapRef.current = null;
        truckMarkerRef.current = null;
        destMarkerRef.current = null;
        routeLineRef.current = null;
        roadRouteLineRef.current = null;
        hasFittedBoundsRef.current = false;
      }
    };
  }, []);

  useEffect(() => {
    if (!mapContainerRef.current || typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(() => {
      mapRef.current?.invalidateSize();
    });
    observer.observe(mapContainerRef.current);
    return () => observer.disconnect();
  }, []);

  // Reset route cache, bounds fit, and stale polyline when switching orders or changing destination
  useEffect(() => {
    routeRequestSeqRef.current += 1;
    inFlightRouteRef.current = false;
    lastRouteSuccessAtRef.current = 0;
    lastRouteAttemptAtRef.current = 0;
    lastRoutedOriginRef.current = null;
    lastRouteProviderRef.current = null;
    hasFittedBoundsRef.current = false;
    lastMetricsKeyRef.current = '';
    setAutoFollow(true);

    if (roadRouteLineRef.current && mapRef.current) {
      mapRef.current.removeLayer(roadRouteLineRef.current);
      roadRouteLineRef.current = null;
    }
  }, [resolvedRouteEndpoint, destLat, destLng]);

  // Vehicle marker & travelled route polyline
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    const hasVehicle = vehicleLat !== null && vehicleLng !== null;
    const hasDest = destLat !== null && destLng !== null;

    if (hasVehicle) {
      if (!truckMarkerRef.current) {
        truckMarkerRef.current = L.marker([vehicleLat, vehicleLng], {
          icon: TRUCK_ICON,
          zIndexOffset: 1000,
        }).addTo(map);
        if (autoFollowRef.current && !hasDest) {
          map.setView([vehicleLat, vehicleLng], Math.max(map.getZoom(), 14));
        }
      } else {
        const from = truckMarkerRef.current.getLatLng();
        if (from.lat !== vehicleLat || from.lng !== vehicleLng) {
          const start = performance.now();
          const duration = 600;
          const animate = (now) => {
            const t = Math.min(1, (now - start) / duration);
            truckMarkerRef.current?.setLatLng([
              from.lat + (vehicleLat - from.lat) * t,
              from.lng + (vehicleLng - from.lng) * t,
            ]);
            if (t < 1) requestAnimationFrame(animate);
          };
          requestAnimationFrame(animate);
          if (autoFollowRef.current && !hasDest) {
            map.panTo([vehicleLat, vehicleLng], { animate: true });
          }
        }
      }
      truckMarkerRef.current.bindPopup(
        `<strong>${escapeHtml(vehicleLabel)}</strong><br/>${escapeHtml(trackingStatus || 'Active')}`
      );
      if (truckMarkerRef.current.getTooltip()) {
        truckMarkerRef.current.setTooltipContent(vehicleTooltip);
      } else {
        truckMarkerRef.current.bindTooltip(vehicleTooltip, {
          permanent: true,
          direction: 'top',
          offset: [0, -18],
        });
      }
    } else if (truckMarkerRef.current) {
      map.removeLayer(truckMarkerRef.current);
      truckMarkerRef.current = null;
    }

    if (validRoutePts.length > 1) {
      if (!routeLineRef.current) {
        routeLineRef.current = L.polyline(validRoutePts, {
          color: '#0F766E',
          weight: 4,
          opacity: 0.85,
        }).addTo(map);
      } else {
        routeLineRef.current.setLatLngs(validRoutePts);
      }
    } else if (routeLineRef.current) {
      map.removeLayer(routeLineRef.current);
      routeLineRef.current = null;
    }
  }, [vehicleLat, vehicleLng, destLat, destLng, routePointsKey, vehicleLabel, vehicleTooltip, trackingStatus]);

  // Customer destination marker (independent of GPS and routing availability)
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    const hasDest = destLat !== null && destLng !== null;
    const hasVehicle = vehicleLat !== null && vehicleLng !== null;

    if (hasDest) {
      if (!destMarkerRef.current) {
        destMarkerRef.current = L.marker([destLat, destLng], { icon: DEST_ICON }).addTo(map);
        if (!hasVehicle && autoFollowRef.current) {
          map.setView([destLat, destLng], 14);
        }
      } else {
        destMarkerRef.current.setLatLng([destLat, destLng]);
      }

      const dedupedAddress = Array.from(
        new Set(
          String(destinationLabel || 'Customer Address')
            .split(',')
            .map((s) => s.trim())
            .filter(Boolean)
        )
      ).join(', ');
      const safeAddress = escapeHtml(dedupedAddress);
      destMarkerRef.current.bindPopup(
        `<div style="max-width:300px;white-space:normal;line-height:1.35;"><strong>${escapeHtml(destinationTooltip)}</strong><br/><span>${safeAddress}</span></div>`,
        { maxWidth: 300 }
      );
      if (destMarkerRef.current.getTooltip()) {
        destMarkerRef.current.setTooltipContent(destinationTooltip);
      } else {
        destMarkerRef.current.bindTooltip(destinationTooltip, {
          permanent: true,
          direction: 'top',
          offset: [0, -18],
        });
      }
    } else if (destMarkerRef.current) {
      map.removeLayer(destMarkerRef.current);
      destMarkerRef.current = null;
    }

    if (hasVehicle && hasDest && !hasFittedBoundsRef.current && autoFollowRef.current) {
      map.fitBounds([[vehicleLat, vehicleLng], [destLat, destLng]], {
        padding: [50, 50],
        maxZoom: 15,
      });
      hasFittedBoundsRef.current = true;
    }
  }, [destLat, destLng, vehicleLat, vehicleLng, destinationLabel, destinationTooltip]);

  // Road routing (TomTom primary, OSRM fallback)
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    const hasVehicle = vehicleLat !== null && vehicleLng !== null;
    const hasDest = destLat !== null && destLng !== null;

    if (!hasVehicle || !hasDest) {
      if (roadRouteLineRef.current) {
        map.removeLayer(roadRouteLineRef.current);
        roadRouteLineRef.current = null;
      }
      emitMetrics({
        distanceKm: null,
        durationSec: null,
        trafficDelayMinutes: null,
        estimatedArrivalTime: null,
        isTrafficAware: false,
        routingProvider: null,
        status: 'unavailable',
      });
      return;
    }

    if (inFlightRouteRef.current) return;

    const now = Date.now();
    const hasSuccessfulRoute = lastRouteSuccessAtRef.current > 0;
    const refreshInterval =
      lastRouteProviderRef.current === 'TomTom' ? TOMTOM_REFRESH_MS : OSRM_REFRESH_MS;
    const movedKm = lastRoutedOriginRef.current
      ? haversineKm(
          lastRoutedOriginRef.current[0],
          lastRoutedOriginRef.current[1],
          vehicleLat,
          vehicleLng
        )
      : Infinity;

    const shouldFetch =
      !hasSuccessfulRoute
        ? now - lastRouteAttemptAtRef.current >= RETRY_BACKOFF_MS
        : (movedKm >= 1 && now - lastRouteAttemptAtRef.current >= 1500) ||
          now - lastRouteSuccessAtRef.current >= refreshInterval ||
          (movedKm >= 0.1 && now - lastRouteAttemptAtRef.current >= OSRM_REFRESH_MS);

    if (!shouldFetch) return;

    if (movedKm >= 5 && autoFollowRef.current && mapRef.current) {
      mapRef.current.fitBounds([[vehicleLat, vehicleLng], [destLat, destLng]], {
        padding: [50, 50],
        maxZoom: 15,
      });
      hasFittedBoundsRef.current = true;
    }

    inFlightRouteRef.current = true;
    lastRouteAttemptAtRef.current = now;
    const reqSeq = ++routeRequestSeqRef.current;
    const originSnapshot = [vehicleLat, vehicleLng];
    const osrmBase = (import.meta.env.VITE_OSRM_BASE_URL || 'https://router.project-osrm.org').replace(/\/+$/, '');

    const applyRoadPolyline = (coords) => {
      if (!mapRef.current || !Array.isArray(coords) || coords.length < 2) return;
      if (!roadRouteLineRef.current) {
        roadRouteLineRef.current = L.polyline(coords, {
          color: '#2563EB',
          weight: 4,
          opacity: 0.9,
        }).addTo(mapRef.current);
      } else {
        roadRouteLineRef.current.setLatLngs(coords);
      }
    };

    const fetchOsrmFallback = () =>
      fetch(`${osrmBase}/route/v1/driving/${vehicleLng},${vehicleLat};${destLng},${destLat}?overview=full&geometries=geojson`)
        .then((r) => (r.ok ? r.json() : null))
        .then((json) => {
          if (reqSeq !== routeRequestSeqRef.current || !mapRef.current) return;
          const route = json?.routes?.[0];
          const coords = (route?.geometry?.coordinates || []).map(([lo, la]) => [la, lo]);
          if (!route || coords.length < 2) {
            if (roadRouteLineRef.current) {
              mapRef.current.removeLayer(roadRouteLineRef.current);
              roadRouteLineRef.current = null;
            }
            emitMetrics({
              distanceKm: null,
              durationSec: null,
              trafficDelayMinutes: null,
              estimatedArrivalTime: null,
              isTrafficAware: false,
              routingProvider: null,
              status: 'unavailable',
            });
            return;
          }
          applyRoadPolyline(coords);
          lastRouteSuccessAtRef.current = Date.now();
          lastRoutedOriginRef.current = originSnapshot;
          lastRouteProviderRef.current = 'OSRM';
          emitMetrics({
            distanceKm: Number((route.distance / 1000).toFixed(2)),
            durationSec: Number(route.duration),
            trafficDelayMinutes: null,
            estimatedArrivalTime: null,
            isTrafficAware: false,
            routingProvider: 'OSRM',
            status: 'ok',
          });
        })
        .catch(() => {
          if (reqSeq !== routeRequestSeqRef.current || !mapRef.current) return;
          if (roadRouteLineRef.current) {
            mapRef.current.removeLayer(roadRouteLineRef.current);
            roadRouteLineRef.current = null;
          }
          emitMetrics({
            distanceKm: null,
            durationSec: null,
            trafficDelayMinutes: null,
            estimatedArrivalTime: null,
            isTrafficAware: false,
            routingProvider: null,
            status: 'unavailable',
          });
        });

    const routeQuerySep = resolvedRouteEndpoint && resolvedRouteEndpoint.includes('?') ? '&' : '?';
    const requestPromise = resolvedRouteEndpoint
      ? api
          .get(
            `${resolvedRouteEndpoint}${routeQuerySep}originLat=${vehicleLat}&originLng=${vehicleLng}&destLat=${destLat}&destLng=${destLng}`
          )
          .then((res) => {
            if (reqSeq !== routeRequestSeqRef.current || !mapRef.current) return;
            const tt = res?.data?.data ?? res?.data ?? null;
            if (tt && Array.isArray(tt.routeCoordinates) && tt.routeCoordinates.length > 1) {
              applyRoadPolyline(tt.routeCoordinates);
              lastRouteSuccessAtRef.current = Date.now();
              lastRoutedOriginRef.current = originSnapshot;
              lastRouteProviderRef.current = tt.routingProvider || 'TomTom';
              emitMetrics({
                distanceKm: tt.remainingDistanceKm,
                durationSec: tt.travelTimeMinutes * 60,
                trafficDelayMinutes: tt.trafficDelayMinutes ?? null,
                estimatedArrivalTime: tt.estimatedArrivalTime ?? null,
                isTrafficAware: Boolean(tt.isTrafficAware),
                routingProvider: tt.routingProvider || 'TomTom',
                status: 'ok',
              });
              return;
            }
            if (import.meta.env.DEV) {
              console.debug('[TomTomRouting] Empty or invalid TomTom response; falling back to OSRM.', {
                hasData: Boolean(tt),
                pointsCount: Array.isArray(tt?.routeCoordinates) ? tt.routeCoordinates.length : 0,
              });
            }
            return fetchOsrmFallback();
          })
          .catch((err) => {
            if (reqSeq !== routeRequestSeqRef.current || !mapRef.current) return;
            if (import.meta.env.DEV) {
              console.debug('[TomTomRouting] Request failed; falling back to OSRM.', {
                status: err?.response?.status ?? null,
                code: err?.response?.data?.code ?? null,
              });
            }
            return fetchOsrmFallback();
          })
      : fetchOsrmFallback();

    Promise.resolve(requestPromise).finally(() => {
      if (reqSeq === routeRequestSeqRef.current) {
        inFlightRouteRef.current = false;
      }
    });
  }, [resolvedRouteEndpoint, vehicleLat, vehicleLng, destLat, destLng]);

  const handleRecenter = () => {
    setAutoFollow(true);
    if (!mapRef.current) return;
    if (vehicleLat !== null && vehicleLng !== null && destLat !== null && destLng !== null) {
      mapRef.current.fitBounds([[vehicleLat, vehicleLng], [destLat, destLng]], {
        padding: [50, 50],
        maxZoom: 15,
      });
    } else if (vehicleLat !== null && vehicleLng !== null) {
      mapRef.current.setView([vehicleLat, vehicleLng], 14, { animate: true });
    } else if (destLat !== null && destLng !== null) {
      mapRef.current.setView([destLat, destLng], 14, { animate: true });
    }
  };

  const handleOpenNavigation = () => {
    if (destLat === null || destLng === null) return;
    const originParam =
      vehicleLat !== null && vehicleLng !== null ? `&origin=${vehicleLat},${vehicleLng}` : '';
    const url = `https://www.google.com/maps/dir/?api=1${originParam}&destination=${destLat},${destLng}&travelmode=driving`;
    window.open(url, '_blank', 'noopener,noreferrer');
  };

  return (
    <div className="relative">
      <div
        ref={mapContainerRef}
        className={`w-full ${heightClass} rounded-xl border border-[#CCFBF1] z-0`}
      />
      <div className="absolute top-2 right-2 z-[400] flex items-center gap-1.5">
        {destLat !== null && destLng !== null && (
          <button
            type="button"
            onClick={handleOpenNavigation}
            className="px-2.5 py-1 rounded-lg bg-[#0F766E] text-white border border-[#0F766E] text-[11px] font-semibold shadow-xs hover:bg-[#0D655E] cursor-pointer"
          >
            Open Navigation
          </button>
        )}
        <button
          type="button"
          onClick={handleRecenter}
          className="px-2.5 py-1 rounded-lg bg-white/95 border border-[#CCFBF1] text-[11px] font-semibold text-[#0F766E] shadow-xs hover:bg-[#CCFBF1] cursor-pointer"
        >
          {autoFollow ? 'Following' : 'Recenter'}
        </button>
      </div>
    </div>
  );
}
