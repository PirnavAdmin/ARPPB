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
  const directLineRef = useRef(null);
  const lastRouteFetchRef = useRef(0);
  const hasFittedBoundsRef = useRef(false);
  const gpsSamplesRef = useRef([]);
  const [autoFollow, setAutoFollow] = useState(true);
  const autoFollowRef = useRef(true);

  useEffect(() => {
    autoFollowRef.current = autoFollow;
  }, [autoFollow]);

  useEffect(() => {
    if (!mapContainerRef.current) return;

    const initialCenter = vehiclePosition || destinationPosition || [20.5937, 78.9629];
    const initialZoom = vehiclePosition || destinationPosition ? 14 : 5;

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
      if (mapRef.current) {
        mapRef.current.remove();
        mapRef.current = null;
        truckMarkerRef.current = null;
        destMarkerRef.current = null;
        routeLineRef.current = null;
        roadRouteLineRef.current = null;
        directLineRef.current = null;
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

  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    if (vehiclePosition) {
      const [lat, lng] = vehiclePosition;
      const nowMs = Date.now();
      const samples = gpsSamplesRef.current;
      const prevSample = samples[samples.length - 1];
      if (!prevSample) {
        samples.push({ lat, lng, ts: nowMs });
      } else {
        const dtSec = (nowMs - prevSample.ts) / 1000;
        const stepKm = haversineKm(prevSample.lat, prevSample.lng, lat, lng);
        const stepSpeedKmh = dtSec > 0 ? (stepKm / dtSec) * 3600 : 0;
        // Filter GPS drift (< 15m) and implausible jumps (> 120 km/h)
        if (dtSec >= 3 && stepKm >= 0.015 && stepSpeedKmh <= 120) {
          samples.push({ lat, lng, ts: nowMs });
          if (samples.length > 20) samples.shift();
        }
      }
      if (!truckMarkerRef.current) {
        truckMarkerRef.current = L.marker([lat, lng], { icon: TRUCK_ICON, zIndexOffset: 1000 }).addTo(map);
        if (autoFollowRef.current && !destinationPosition) {
          map.setView([lat, lng], Math.max(map.getZoom(), 14));
        }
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
          if (autoFollowRef.current && !destinationPosition) {
            map.panTo([lat, lng], { animate: true });
          }
        }
      }
      truckMarkerRef.current.bindPopup(
        `<strong>${vehicleLabel}</strong><br/>${trackingStatus || 'Active'}`
      );
      if (!truckMarkerRef.current.getTooltip()) {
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

    const pts = Array.isArray(routePoints)
      ? routePoints
          .map((p) => getValidLatLng(p.latitude, p.longitude))
          .filter(Boolean)
      : [];

    if (pts.length > 1) {
      if (!routeLineRef.current) {
        routeLineRef.current = L.polyline(pts, {
          color: '#0F766E',
          weight: 4,
          opacity: 0.85,
        }).addTo(map);
      } else {
        routeLineRef.current.setLatLngs(pts);
      }
    } else if (routeLineRef.current) {
      map.removeLayer(routeLineRef.current);
      routeLineRef.current = null;
    }

    if (destinationPosition) {
      const [dLat, dLng] = destinationPosition;
      if (!destMarkerRef.current) {
        destMarkerRef.current = L.marker([dLat, dLng], { icon: DEST_ICON }).addTo(map);
      } else {
        destMarkerRef.current.setLatLng([dLat, dLng]);
      }
      const dedupedAddress = Array.from(
        new Set(
          String(destinationLabel || 'Customer Address')
            .split(',')
            .map((s) => s.trim())
            .filter(Boolean)
        )
      ).join(', ');
      const safeAddress = dedupedAddress
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;');
      destMarkerRef.current.bindPopup(
        `<div style="max-width:300px;white-space:normal;line-height:1.35;"><strong>Customer Delivery Location</strong><br/><span>${safeAddress}</span></div>`,
        { maxWidth: 300 }
      );
      if (!destMarkerRef.current.getTooltip()) {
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

    if (vehiclePosition && destinationPosition) {
      if (!hasFittedBoundsRef.current && autoFollowRef.current) {
        map.fitBounds([vehiclePosition, destinationPosition], { padding: [50, 50], maxZoom: 15 });
        hasFittedBoundsRef.current = true;
      }

      const [lat, lng] = vehiclePosition;
      const [dLat, dLng] = destinationPosition;
      const osrmBase = (import.meta.env.VITE_OSRM_BASE_URL || 'https://router.project-osrm.org').replace(/\/+$/, '');
      const now = Date.now();
      const throttleMs = orderId ? 300000 : 30000;

      if (now - lastRouteFetchRef.current > throttleMs) {
        lastRouteFetchRef.current = now;

        const fetchOsrmFallback = () =>
          fetch(`${osrmBase}/route/v1/driving/${lng},${lat};${dLng},${dLat}?overview=full&geometries=geojson`)
            .then((r) => (r.ok ? r.json() : null))
            .then((json) => {
              const route = json?.routes?.[0];
              if (!route || !mapRef.current) {
                onRouteMetricsChange?.({ distanceKm: null, durationSec: null, trafficDelayMinutes: null, isTrafficAware: false, status: 'unavailable' });
                return;
              }
              const coords = (route.geometry?.coordinates || []).map(([lo, la]) => [la, lo]);
              if (coords.length > 1) {
                if (!roadRouteLineRef.current) {
                  roadRouteLineRef.current = L.polyline(coords, {
                    color: '#2563EB',
                    weight: 4,
                    opacity: 0.9,
                  }).addTo(mapRef.current);
                } else {
                  roadRouteLineRef.current.setLatLngs(coords);
                }
              }
              const remainingKm = Number((route.distance / 1000).toFixed(2));
              onRouteMetricsChange?.({
                distanceKm: remainingKm,
                durationSec: Number(route.duration),
                trafficDelayMinutes: null,
                isTrafficAware: false,
                routingProvider: 'OSRM',
                status: 'ok',
              });
            })
            .catch(() => {
              onRouteMetricsChange?.({ distanceKm: null, durationSec: null, trafficDelayMinutes: null, isTrafficAware: false, status: 'unavailable' });
            });

        const resolvedRouteEndpoint =
          routeEndpoint ||
          (orderId ? `/api/v1/vendor/orders/${encodeURIComponent(orderId)}/tracking/route` : null);

        if (resolvedRouteEndpoint) {
          api
            .get(`${resolvedRouteEndpoint}?originLat=${lat}&originLng=${lng}&destLat=${dLat}&destLng=${dLng}`)
            .then((res) => {
              const tt = res?.data?.data ?? res?.data ?? null;
              if (tt && Array.isArray(tt.routeCoordinates) && tt.routeCoordinates.length > 1 && mapRef.current) {
                if (!roadRouteLineRef.current) {
                  roadRouteLineRef.current = L.polyline(tt.routeCoordinates, {
                    color: '#2563EB',
                    weight: 4,
                    opacity: 0.9,
                  }).addTo(mapRef.current);
                } else {
                  roadRouteLineRef.current.setLatLngs(tt.routeCoordinates);
                }
                onRouteMetricsChange?.({
                  distanceKm: tt.remainingDistanceKm,
                  durationSec: tt.travelTimeMinutes * 60,
                  trafficDelayMinutes: tt.trafficDelayMinutes,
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
              if (import.meta.env.DEV) {
                console.debug('[TomTomRouting] Request failed; falling back to OSRM.', {
                  status: err?.response?.status ?? null,
                });
              }
              return fetchOsrmFallback();
            });
        } else {
          fetchOsrmFallback();
        }
      }
    } else {
      if (roadRouteLineRef.current) {
        map.removeLayer(roadRouteLineRef.current);
        roadRouteLineRef.current = null;
      }
      onRouteMetricsChange?.({ distanceKm: null, durationSec: null, status: 'unavailable' });
    }
  }, [vehiclePosition, destinationPosition, routePoints, vehicleLabel, destinationLabel, trackingStatus, onRouteMetricsChange]);

  const handleRecenter = () => {
    setAutoFollow(true);
    if (!mapRef.current) return;
    if (vehiclePosition && destinationPosition) {
      mapRef.current.fitBounds([vehiclePosition, destinationPosition], { padding: [40, 40], maxZoom: 15 });
    } else if (vehiclePosition) {
      mapRef.current.setView(vehiclePosition, 14, { animate: true });
    } else if (destinationPosition) {
      mapRef.current.setView(destinationPosition, 14, { animate: true });
    }
  };

  const handleOpenNavigation = () => {
    if (!destinationPosition) return;
    const [dLat, dLng] = destinationPosition;
    const originParam = vehiclePosition ? `&origin=${vehiclePosition[0]},${vehiclePosition[1]}` : '';
    const url = `https://www.google.com/maps/dir/?api=1${originParam}&destination=${dLat},${dLng}&travelmode=driving`;
    window.open(url, '_blank', 'noopener,noreferrer');
  };

  return (
    <div className="relative">
      <div
        ref={mapContainerRef}
        className={`w-full ${heightClass} rounded-xl border border-[#CCFBF1] z-0`}
      />
      <div className="absolute top-2 right-2 z-[400] flex items-center gap-1.5">
        {destinationPosition && (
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
