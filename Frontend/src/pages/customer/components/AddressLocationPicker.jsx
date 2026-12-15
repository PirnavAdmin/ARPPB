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

export function AddressLocationPicker({ latitude, longitude, onChange }) {
  const containerRef = useRef(null);
  const mapRef = useRef(null);
  const markerRef = useRef(null);
  const onChangeRef = useRef(onChange);
  const geocodeRequestRef = useRef(0);

  useEffect(() => {
    onChangeRef.current = onChange;
  }, [onChange]);

  const [isLocating, setIsLocating] = useState(false);
  const [geoError, setGeoError] = useState('');
  const [mapError, setMapError] = useState('');
  const [coarseCandidate, setCoarseCandidate] = useState(null);
  const tileLayerRef = useRef(null);
  const accuracyCircleRef = useRef(null);

  const clearAccuracyCircle = () => {
    if (accuracyCircleRef.current) {
      accuracyCircleRef.current.remove();
      accuracyCircleRef.current = null;
    }
  };

  const notifyWithReverseGeocode = async (nextLat, nextLng) => {
    const requestId = ++geocodeRequestRef.current;
    onChangeRef.current?.(nextLat, nextLng, null);
    try {
      const response = await api.get('/api/v1/customer/location/reverse-geocode', {
        params: { lat: nextLat, lng: nextLng },
      });
      const resolved = response?.data?.success ? response.data.data : null;
      if (resolved && requestId === geocodeRequestRef.current) {
        onChangeRef.current?.(nextLat, nextLng, resolved);
        return true;
      }
      if (!resolved && requestId === geocodeRequestRef.current) {
        setGeoError('Location detected, but the address service returned no address. Please enter address details manually.');
      }
      return false;
    } catch (error) {
      if (requestId !== geocodeRequestRef.current) return;
      const status = error?.response?.status;
      const message = status === 401 || status === 403
        ? 'Please sign in again to look up this address.'
        : status === 404
          ? 'The address lookup service is unavailable. Please enter address details manually.'
          : status >= 500
            ? 'The address service is temporarily unavailable. Please enter address details manually.'
            : error?.response
              ? 'The address lookup request was rejected. Please enter address details manually.'
              : 'Could not connect to the address service. Please check your connection and enter address details manually.';
      setGeoError(message);
      return false;
    }
  };

  const hasCoords =
    latitude !== null &&
    latitude !== undefined &&
    longitude !== null &&
    longitude !== undefined &&
    Number.isFinite(Number(latitude)) &&
    Number.isFinite(Number(longitude));

  useEffect(() => {
    const el = containerRef.current;
    if (!el || mapRef.current) return undefined;

    let map;
    try {
      map = L.map(el, {
        center: [0, 0],
        zoom: 2,
        scrollWheelZoom: true,
      });

      attachTileLayerWithFallback(map, {
        mapView: 'standard',
        currentLayerRef: tileLayerRef,
        onTileLoad: () => setMapError(''),
        onTileError: () =>
          setMapError('Map tiles could not be loaded. You can still use GPS or retry later.'),
      });

      map.on('click', (e) => {
        const nextLat = toFixedCoord(e.latlng.lat);
        const nextLng = toFixedCoord(e.latlng.lng);
        if (nextLat !== null && nextLng !== null) {
          setGeoError('');
          setCoarseCandidate(null);
          clearAccuracyCircle();
          notifyWithReverseGeocode(nextLat, nextLng);
        }
      });

      mapRef.current = map;

      // Ensure Leaflet recalculates dimensions once modal animation settles
      setTimeout(() => {
        map.invalidateSize();
      }, 150);
    } catch {
      setMapError('Unable to initialize the interactive map.');
    }

    return () => {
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

    if (hasCoords) {
      const latNum = Number(latitude);
      const lngNum = Number(longitude);

      if (!markerRef.current) {
        const marker = L.marker([latNum, lngNum], { draggable: true }).addTo(map);
        marker.on('dragend', () => {
          const pos = marker.getLatLng();
          const nextLat = toFixedCoord(pos.lat);
          const nextLng = toFixedCoord(pos.lng);
          if (nextLat !== null && nextLng !== null) {
            setGeoError('');
            setCoarseCandidate(null);
            clearAccuracyCircle();
            notifyWithReverseGeocode(nextLat, nextLng);
          }
        });
        markerRef.current = marker;
      } else {
        markerRef.current.setLatLng([latNum, lngNum]);
      }

      map.setView([latNum, lngNum], Math.max(map.getZoom(), 15), { animate: false });
      map.invalidateSize();
    } else {
      if (markerRef.current) {
        markerRef.current.remove();
        markerRef.current = null;
      }
      map.fitWorld();
    }
  }, [hasCoords, latitude, longitude]);

  const applyDetectedLocation = async (nextLat, nextLng, accuracyMeters = null) => {
    clearAccuracyCircle();
    setCoarseCandidate(null);
    if (mapRef.current) {
      mapRef.current.setView([nextLat, nextLng], 16, { animate: false });
      mapRef.current.invalidateSize();
    }
    const resolved = await notifyWithReverseGeocode(nextLat, nextLng);
    if (resolved) {
      const accLabel = formatAccuracyLabel(accuracyMeters);
      toast.success(accLabel ? `Current location detected (${accLabel}).` : 'Current location detected.');
    }
  };

  const handleUseCurrentLocation = async () => {
    if (typeof navigator === 'undefined' || !navigator.geolocation) {
      setGeoError('Geolocation is not supported by your browser.');
      return;
    }

    setGeoError('');
    setCoarseCandidate(null);
    clearAccuracyCircle();
    setIsLocating(true);

    try {
      const { lat: nextLat, lng: nextLng, accuracy, isCoarse } = await detectRefinedBrowserLocation({
        targetAccuracyMeters: 80,
        maxWaitMs: 4000,
        timeoutMs: 10000,
      });

      if (isCoarse) {
        setCoarseCandidate({ lat: nextLat, lng: nextLng, accuracy });
        if (mapRef.current) {
          clearAccuracyCircle();
          accuracyCircleRef.current = L.circle([nextLat, nextLng], {
            radius: Math.min(accuracy || 3000, 25000),
            color: '#D97706',
            fillColor: '#F59E0B',
            fillOpacity: 0.15,
            weight: 1.5,
          }).addTo(mapRef.current);
          mapRef.current.setView([nextLat, nextLng], 12, { animate: false });
          mapRef.current.invalidateSize();
        }
        toast.warning(
          `Browser returned an approximate network/IP location (${formatAccuracyLabel(accuracy)}). Click the map pin to pick your exact address.`
        );
        return;
      }

      await applyDetectedLocation(nextLat, nextLng, accuracy);
    } catch (err) {
      if (err?.code === 1) {
        setGeoError(
          'Location permission was denied. Please allow location access or click on the map to pin your address.'
        );
      } else if (err?.code === 2) {
        setGeoError(
          'Your current location is unavailable. Please check device location settings or click on the map.'
        );
      } else if (err?.code === 3) {
        setGeoError('Location request timed out. Please try again or pin your address on the map.');
      } else {
        setGeoError(err?.message || 'Unable to retrieve your current location.');
      }
    } finally {
      setIsLocating(false);
    }
  };

  return (
    <div className="space-y-2 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] p-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <span className="font-semibold text-[#0F172A] block">
            Pin Delivery Location (Optional)
          </span>
          <span className="text-[11px] text-[#64748B]">
            Click on the map, drag the marker, or use your current GPS location.
          </span>
        </div>

        <div className="flex items-center gap-1.5">
          {hasCoords && (
            <button
              type="button"
              onClick={() => {
                setGeoError('');
                onChange?.(null, null);
              }}
              className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-[11px] font-semibold border border-[#E2E8F0] bg-white text-[#64748B] hover:text-[#0F172A] cursor-pointer"
            >
              <X className="w-3 h-3" />
              <span>Clear</span>
            </button>
          )}
          <button
            type="button"
            onClick={handleUseCurrentLocation}
            disabled={isLocating}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-[11px] font-bold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white disabled:opacity-60 transition-colors cursor-pointer"
          >
            {isLocating ? (
              <>
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
                <span>Detecting...</span>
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

      <div
        ref={containerRef}
        className="w-full h-48 rounded-lg border border-[#E2E8F0] bg-white overflow-hidden z-0"
        aria-label="Interactive delivery address map"
      />

      {hasCoords ? (
        <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] text-[#0F766E] bg-white px-2.5 py-1.5 rounded-lg border border-[#14B8A6]/30">
          <span className="inline-flex items-center gap-1 font-semibold">
            <MapPin className="w-3.5 h-3.5 shrink-0" />
            <span>Selected Coordinates:</span>
          </span>
          <span className="font-mono font-bold text-[#0F172A]">
            Lat {Number(latitude).toFixed(7)}, Lng {Number(longitude).toFixed(7)}
          </span>
        </div>
      ) : (
        <p className="text-[11px] text-[#64748B]">
          No coordinates pinned yet (optional — you can still save the address without pinning).
        </p>
      )}

      {coarseCandidate && (
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2 p-2.5 rounded-lg bg-amber-50 border border-amber-200 text-amber-900 text-xs">
          <span>
            Approximate network/IP location detected ({formatAccuracyLabel(coarseCandidate.accuracy)}). Existing address was kept; click the map or drag the pin for exact delivery coordinates.
          </span>
          <button
            type="button"
            onClick={async () => {
              const candidate = coarseCandidate;
              setIsLocating(true);
              try {
                await applyDetectedLocation(candidate.lat, candidate.lng, candidate.accuracy);
              } finally {
                setIsLocating(false);
              }
            }}
            className="px-2.5 py-1 rounded-lg text-[11px] font-semibold bg-amber-600 text-white hover:bg-amber-700 cursor-pointer shrink-0"
          >
            Use Approximate Location
          </button>
        </div>
      )}

      {geoError && (
        <p className="flex items-start gap-1.5 text-[11px] text-[#DC2626] bg-red-50 border border-red-200 rounded-lg px-2.5 py-1.5">
          <AlertCircle className="w-3.5 h-3.5 shrink-0 mt-0.5" />
          <span>{geoError}</span>
        </p>
      )}

      {mapError && (
        <p className="flex items-start gap-1.5 text-[11px] text-amber-800 bg-amber-50 border border-amber-200 rounded-lg px-2.5 py-1.5">
          <AlertCircle className="w-3.5 h-3.5 shrink-0 mt-0.5" />
          <span>{mapError}</span>
        </p>
      )}
    </div>
  );
}

export default AddressLocationPicker;
