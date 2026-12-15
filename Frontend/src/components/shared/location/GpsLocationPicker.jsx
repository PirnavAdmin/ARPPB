import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import markerIcon2x from 'leaflet/dist/images/marker-icon-2x.png';
import markerIcon from 'leaflet/dist/images/marker-icon.png';
import markerShadow from 'leaflet/dist/images/marker-shadow.png';
import { LocateFixed, MapPin, Loader2, AlertCircle, X } from 'lucide-react';
import { toast } from 'sonner';
import api from '../../../API/Config';
import {
  toFixedCoord,
  formatAccuracyLabel,
  detectRefinedBrowserLocation,
  attachTileLayerWithFallback,
} from '../../../utils/locationHelpers';

L.Icon.Default.mergeOptions({
  iconRetinaUrl: markerIcon2x,
  iconUrl: markerIcon,
  shadowUrl: markerShadow,
});

/**
 * Shared GPS-Based Live Location Picker for Farmer, Vendor, and Middleman My Profile.
 * Uses browser navigator.geolocation + Leaflet map + OpenStreetMap Nominatim reverse geocoding.
 * Does not depend on or modify Customer Portal endpoints.
 */
export default function GpsLocationPicker({
  portal = 'vendor',
  latitude,
  longitude,
  disabled = false,
  disabledHint = 'Click Edit Profile to adjust the map pin or detect your current location.',
  title = 'Business Location Map & GPS Pin',
  onLocationResolved,
}) {
  const containerRef = useRef(null);
  const mapRef = useRef(null);
  const markerRef = useRef(null);
  const onResolvedRef = useRef(onLocationResolved);
  const disabledRef = useRef(disabled);
  const portalRef = useRef(portal);
  const geocodeRequestRef = useRef(0);

  useEffect(() => {
    onResolvedRef.current = onLocationResolved;
  }, [onLocationResolved]);

  useEffect(() => {
    disabledRef.current = disabled;
  }, [disabled]);

  useEffect(() => {
    portalRef.current = portal;
  }, [portal]);

  const [isLocating, setIsLocating] = useState(false);
  const [isResolvingAddress, setIsResolvingAddress] = useState(false);
  const [geoError, setGeoError] = useState('');
  const [mapError, setMapError] = useState('');
  const [mapView, setMapView] = useState('standard');
  const [detectedAccuracy, setDetectedAccuracy] = useState(null);
  const [coarseCandidate, setCoarseCandidate] = useState(null);
  const tileLayerRef = useRef(null);
  const accuracyCircleRef = useRef(null);

  const clearAccuracyCircle = () => {
    if (accuracyCircleRef.current) {
      accuracyCircleRef.current.remove();
      accuracyCircleRef.current = null;
    }
  };

  const hasCoords =
    latitude !== null &&
    latitude !== undefined &&
    latitude !== '' &&
    longitude !== null &&
    longitude !== undefined &&
    longitude !== '' &&
    Number.isFinite(Number(latitude)) &&
    Number.isFinite(Number(longitude)) &&
    !(Number(latitude) === 0 && Number(longitude) === 0);

  const reverseGeocode = async (nextLat, nextLng) => {
    const requestId = ++geocodeRequestRef.current;
    setIsResolvingAddress(true);
    setGeoError('');
    // Immediately reflect coordinates on the map and coordinate fields
    onResolvedRef.current?.(nextLat, nextLng, null);

    try {
      const response = await api.get(`/api/v1/${portalRef.current}/location/reverse-geocode`, {
        params: { lat: nextLat, lng: nextLng },
      });
      if (requestId !== geocodeRequestRef.current) return false;

      const data = response?.data?.success ? response.data.data : null;
      if (!data) {
        setGeoError(
          response?.data?.message ||
            'Coordinates captured, but reverse geocoding returned no address details. Please review or complete the address fields manually.'
        );
        return false;
      }

      const resolved = {
        address: data.address || '',
        village: data.village || data.locality || data.area || data.city || '',
        locality: data.locality || '',
        area: data.area || '',
        mandal: data.mandal || '',
        city: data.city || '',
        district: data.district || '',
        state: data.state || '',
        pinCode: String(data.pinCode || '').replace(/\D/g, '').slice(0, 6),
        country: data.country || '',
        latitude: nextLat,
        longitude: nextLng,
      };

      const hasAnyField = Boolean(
        resolved.address ||
          resolved.village ||
          resolved.mandal ||
          resolved.district ||
          resolved.state ||
          resolved.pinCode ||
          resolved.country
      );

      if (!hasAnyField) {
        setGeoError(
          'Coordinates captured, but reverse geocoding returned no address details. Please complete the address fields manually.'
        );
        return false;
      }

      onResolvedRef.current?.(nextLat, nextLng, resolved);
      return true;
    } catch (error) {
      if (requestId !== geocodeRequestRef.current) return false;
      const status = error?.response?.status;
      setGeoError(
        status === 401 || status === 403
          ? 'Your session expired. Please sign in again to look up this address.'
          : 'Coordinates captured, but reverse geocoding failed. Please review or enter the address fields manually.'
      );
      return false;
    } finally {
      if (requestId === geocodeRequestRef.current) {
        setIsResolvingAddress(false);
      }
    }
  };

  useEffect(() => {
    const el = containerRef.current;
    if (!el || mapRef.current) return undefined;

    let map;
    let resizeObserver;
    try {
      map = L.map(el, {
        center: hasCoords ? [Number(latitude), Number(longitude)] : [20.5937, 78.9629],
        zoom: hasCoords ? 16 : 5,
        scrollWheelZoom: true,
      });

      map.on('click', (e) => {
        if (disabledRef.current) return;
        const clickedLat = toFixedCoord(e.latlng.lat);
        const clickedLng = toFixedCoord(e.latlng.lng);
        if (clickedLat !== null && clickedLng !== null) {
          clearAccuracyCircle();
          setCoarseCandidate(null);
          setDetectedAccuracy(null);
          reverseGeocode(clickedLat, clickedLng);
        }
      });

      mapRef.current = map;
      attachTileLayerWithFallback(map, {
        mapView: 'standard',
        currentLayerRef: tileLayerRef,
        onTileLoad: () => setMapError(''),
        onTileError: () =>
          setMapError(
            'Map tiles could not be loaded. You can still search an address, use GPS, or enter address details manually.'
          ),
      });
      setTimeout(() => map.invalidateSize(), 150);

      if (typeof ResizeObserver !== 'undefined') {
        resizeObserver = new ResizeObserver(() => {
          map.invalidateSize();
        });
        resizeObserver.observe(el);
      }
    } catch {
      setMapError('Interactive map failed to initialize. You can still enter the address fields manually.');
    }

    return () => {
      if (resizeObserver) {
        resizeObserver.disconnect();
      }
      clearAccuracyCircle();
      if (markerRef.current) {
        markerRef.current.remove();
        markerRef.current = null;
      }
      if (mapRef.current) {
        mapRef.current.remove();
        mapRef.current = null;
      }
    };
  }, []);

  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;
    attachTileLayerWithFallback(map, {
      mapView,
      currentLayerRef: tileLayerRef,
      onTileLoad: () => setMapError(''),
      onTileError: () =>
        setMapError('Map tiles could not be loaded. You can still use GPS or enter address details manually.'),
    });
  }, [mapView]);

  const handleToggleMapView = () => {
    setMapView((prev) => (prev === 'standard' ? 'satellite' : 'standard'));
  };

  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    if (hasCoords) {
      const latNum = Number(latitude);
      const lngNum = Number(longitude);
      if (!markerRef.current) {
        const marker = L.marker([latNum, lngNum], { draggable: !disabled }).addTo(map);
        marker.on('dragend', () => {
          if (disabledRef.current) return;
          const pos = marker.getLatLng();
          const nextLat = toFixedCoord(pos.lat);
          const nextLng = toFixedCoord(pos.lng);
          if (nextLat !== null && nextLng !== null) {
            clearAccuracyCircle();
            setCoarseCandidate(null);
            setDetectedAccuracy(null);
            reverseGeocode(nextLat, nextLng);
          }
        });
        markerRef.current = marker;
      } else {
        markerRef.current.setLatLng([latNum, lngNum]);
        if (markerRef.current.dragging) {
          if (disabled) markerRef.current.dragging.disable();
          else markerRef.current.dragging.enable();
        }
      }
      map.setView([latNum, lngNum], Math.max(map.getZoom(), 15), { animate: false });
      map.invalidateSize();
    } else if (markerRef.current) {
      markerRef.current.remove();
      markerRef.current = null;
    }
  }, [latitude, longitude, hasCoords, disabled]);

  const applyDetectedCoordinates = async (nextLat, nextLng, accuracyMeters = null) => {
    clearAccuracyCircle();
    setCoarseCandidate(null);
    setDetectedAccuracy(accuracyMeters);
    const ok = await reverseGeocode(nextLat, nextLng);
    const accLabel = formatAccuracyLabel(accuracyMeters);
    if (ok) {
      toast.success(
        accLabel
          ? `Current location detected (${accLabel}) and address populated.`
          : 'Current location detected and address details populated.'
      );
    } else {
      toast.warning(
        'GPS coordinates captured, but address lookup failed. Please review or complete the address fields manually.'
      );
    }
  };

  const handleUseCurrentLocation = async () => {
    if (disabled || isLocating) return;
    setGeoError('');
    setCoarseCandidate(null);
    clearAccuracyCircle();

    if (typeof window === 'undefined' || !('geolocation' in navigator)) {
      const msg =
        'Browser location access is not supported on this device. Please search an address or pin your location on the map.';
      setGeoError(msg);
      toast.error(msg);
      return;
    }

    const isLocalhost =
      window.location.hostname === 'localhost' ||
      window.location.hostname === '127.0.0.1' ||
      window.location.hostname === '[::1]';
    if (window.isSecureContext === false && !isLocalhost) {
      const msg =
        'Current location detection requires a secure HTTPS connection. Please search an address or pin your location on the map.';
      setGeoError(msg);
      toast.error(msg);
      return;
    }

    setIsLocating(true);
    try {
      const { lat: nextLat, lng: nextLng, accuracy, isCoarse } = await detectRefinedBrowserLocation({
        targetAccuracyMeters: 80,
        maxWaitMs: 4000,
        timeoutMs: 12000,
      });

      if (isCoarse) {
        const accLabel = formatAccuracyLabel(accuracy) || '> 1.5 km';
        setCoarseCandidate({ lat: nextLat, lng: nextLng, accuracy });
        const map = mapRef.current;
        if (map) {
          clearAccuracyCircle();
          accuracyCircleRef.current = L.circle([nextLat, nextLng], {
            radius: Math.min(accuracy || 3000, 25000),
            color: '#D97706',
            fillColor: '#F59E0B',
            fillOpacity: 0.15,
            weight: 1.5,
          }).addTo(map);
          map.setView([nextLat, nextLng], 12, { animate: false });
          map.invalidateSize();
        }
        toast.warning(
          `Your device returned a coarse network/IP location (${accLabel}). Use Address Search or pin your exact location on the map.`
        );
        return;
      }

      await applyDetectedCoordinates(nextLat, nextLng, accuracy);
    } catch (err) {
      let msg =
        'Unable to detect your current location. Please search an address or place the pin on the map.';
      if (err?.code === 1) {
        msg =
          'Location permission was denied. Please allow location access in your browser settings or select your location on the map.';
      } else if (err?.code === 2) {
        msg =
          'Location services are disabled or your position is currently unavailable. Please enable device location services or enter your address manually.';
      } else if (err?.code === 3) {
        msg =
          'Location detection timed out. Please try again or search/pin your business location on the map.';
      }
      setGeoError(msg);
      toast.error(msg);
    } finally {
      setIsLocating(false);
    }
  };

  return (
    <div className="space-y-2.5 rounded-xl border border-slate-200 bg-slate-50/70 p-3.5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-xs font-semibold text-slate-700">
          <MapPin className="w-4 h-4 text-[#0F766E]" />
          <span>{title}</span>
          {isResolvingAddress && !isLocating && (
            <span className="inline-flex items-center gap-1 text-[11px] font-medium text-[#0F766E]">
              <Loader2 className="w-3 h-3 animate-spin" />
              <span>Resolving address...</span>
            </span>
          )}
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <button
            type="button"
            onClick={handleToggleMapView}
            className="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg text-xs font-semibold bg-white text-slate-700 border border-slate-300 hover:bg-slate-100 transition-colors cursor-pointer"
          >
            <span>{mapView === 'satellite' ? 'Standard Map' : 'Satellite View'}</span>
          </button>

          <button
            type="button"
            onClick={handleUseCurrentLocation}
            disabled={disabled || isLocating}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer"
          >
            {isLocating ? (
              <>
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
                <span>Detecting Location...</span>
              </>
            ) : (
              <>
                <LocateFixed className="w-3.5 h-3.5" />
                <span>Use Current Location</span>
              </>
            )}
          </button>
        </div>
      </div>

      {coarseCandidate && (
        <div
          role="alert"
          className="flex flex-col sm:flex-row sm:items-center justify-between gap-2.5 p-3 rounded-lg bg-amber-50 border border-amber-200 text-amber-900 text-xs"
        >
          <div className="flex items-start gap-2">
            <AlertCircle className="w-4 h-4 text-amber-600 shrink-0 mt-0.5" />
            <div>
              <p className="font-semibold">
                Approximate network/IP location detected ({formatAccuracyLabel(coarseCandidate.accuracy) || 'coarse'} accuracy)
              </p>
              <p className="text-[11px] text-amber-800 mt-0.5">
                Desktop browsers without GPS often snap to your ISP gateway instead of your actual address. Existing address fields were kept intact — please search your address below or click/drag the map pin.
              </p>
            </div>
          </div>
          <div className="flex items-center gap-2 shrink-0">
            <button
              type="button"
              onClick={async () => {
                const candidate = coarseCandidate;
                setIsLocating(true);
                try {
                  await applyDetectedCoordinates(candidate.lat, candidate.lng, candidate.accuracy);
                } finally {
                  setIsLocating(false);
                }
              }}
              className="px-2.5 py-1.5 rounded-lg text-[11px] font-semibold bg-amber-600 text-white hover:bg-amber-700 cursor-pointer"
            >
              Use Approximate Location
            </button>
            <button
              type="button"
              onClick={() => {
                clearAccuracyCircle();
                setCoarseCandidate(null);
              }}
              aria-label="Dismiss approximate location notice"
              className="text-amber-600 hover:text-amber-800 cursor-pointer p-1"
            >
              <X className="w-3.5 h-3.5" />
            </button>
          </div>
        </div>
      )}

      {geoError && (
        <div
          role="alert"
          className="flex items-start justify-between gap-2 p-2.5 rounded-lg bg-amber-50 border border-amber-200 text-amber-800 text-xs"
        >
          <div className="flex items-start gap-2">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{geoError}</span>
          </div>
          <button
            type="button"
            onClick={() => setGeoError('')}
            aria-label="Dismiss location notice"
            className="text-amber-600 hover:text-amber-800 cursor-pointer"
          >
            <X className="w-3.5 h-3.5" />
          </button>
        </div>
      )}

      {mapError && (
        <div className="p-2 rounded-lg bg-slate-100 text-slate-600 text-[11px]">
          {mapError}
        </div>
      )}

      <div
        ref={containerRef}
        className={`w-full h-56 sm:h-64 rounded-lg border border-slate-200 overflow-hidden bg-slate-100 z-0 ${
          disabled ? 'cursor-default' : 'cursor-crosshair'
        }`}
      />

      <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] text-slate-500">
        <span>
          {disabled
            ? disabledHint
            : 'Click anywhere on the map or drag the marker pin to populate address details automatically.'}
        </span>
        <span className="font-mono font-medium text-slate-700">
          {hasCoords
            ? `Lat: ${Number(latitude).toFixed(6)}, Lng: ${Number(longitude).toFixed(6)}${
                formatAccuracyLabel(detectedAccuracy) ? ` (${formatAccuracyLabel(detectedAccuracy)})` : ''
              }`
            : 'Lat: — , Lng: —'}
        </span>
      </div>
    </div>
  );
}
