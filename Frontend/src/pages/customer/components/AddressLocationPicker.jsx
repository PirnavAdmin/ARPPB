import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import markerIcon2x from 'leaflet/dist/images/marker-icon-2x.png';
import markerIcon from 'leaflet/dist/images/marker-icon.png';
import markerShadow from 'leaflet/dist/images/marker-shadow.png';
import { LocateFixed, MapPin, Loader2, AlertCircle, X } from 'lucide-react';
import api from '../../../API/Config';

L.Icon.Default.mergeOptions({
  iconRetinaUrl: markerIcon2x,
  iconUrl: markerIcon,
  shadowUrl: markerShadow,
});

function toFixedCoord(val) {
  const num = Number(val);
  return Number.isFinite(num) ? Number(num.toFixed(7)) : null;
}

export function AddressLocationPicker({ latitude, longitude, onChange }) {
  const containerRef = useRef(null);
  const mapRef = useRef(null);
  const markerRef = useRef(null);
  const onChangeRef = useRef(onChange);

  useEffect(() => {
    onChangeRef.current = onChange;
  }, [onChange]);

  const [isLocating, setIsLocating] = useState(false);
  const [geoError, setGeoError] = useState('');
  const [mapError, setMapError] = useState('');

  const notifyWithReverseGeocode = async (nextLat, nextLng) => {
    try {
      const response = await api.get('/api/v1/customer/location/reverse-geocode', {
        params: { lat: nextLat, lng: nextLng },
      });
      const resolved = response?.data?.success ? response.data.data : null;
      if (resolved) {
        onChangeRef.current?.(nextLat, nextLng, resolved);
        return;
      }
    } catch {
      // Fall through to client-side reverse geocoding fallback
    }

    try {
      const res = await fetch(
        `https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=${encodeURIComponent(nextLat)}&longitude=${encodeURIComponent(nextLng)}&localityLanguage=en`
      );
      if (res.ok) {
        const data = await res.json();
        const locality = data?.locality || '';
        const city = data?.city || locality || '';
        const state = data?.principalSubdivision || '';
        const pinCode = data?.postcode || '';
        const address = [locality, city, state, pinCode].filter(Boolean).join(', ');
        onChangeRef.current?.(nextLat, nextLng, {
          address,
          locality,
          city,
          district: city,
          state,
          pinCode,
          latitude: nextLat,
          longitude: nextLng,
        });
        return;
      }
    } catch {
      // Ignore fallback error and show manual entry message
    }

    setGeoError('Location detected, but address lookup failed. Please enter address details manually.');
    onChangeRef.current?.(nextLat, nextLng, null);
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

      const tiles = L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '&copy; OpenStreetMap contributors',
        maxZoom: 19,
      });

      tiles.on('tileerror', () => {
        setMapError('Map tiles could not be loaded. You can still use GPS or retry later.');
      });
      tiles.on('load', () => {
        setMapError('');
      });
      tiles.addTo(map);

      map.on('click', (e) => {
        const nextLat = toFixedCoord(e.latlng.lat);
        const nextLng = toFixedCoord(e.latlng.lng);
        if (nextLat !== null && nextLng !== null) {
          setGeoError('');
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
            notifyWithReverseGeocode(nextLat, nextLng);
          }
        });
        markerRef.current = marker;
      } else {
        markerRef.current.setLatLng([latNum, lngNum]);
      }

      map.setView([latNum, lngNum], Math.max(map.getZoom(), 15));
    } else {
      if (markerRef.current) {
        markerRef.current.remove();
        markerRef.current = null;
      }
      map.fitWorld();
    }
  }, [hasCoords, latitude, longitude]);

  const handleUseCurrentLocation = () => {
    if (typeof navigator === 'undefined' || !navigator.geolocation) {
      setGeoError('Geolocation is not supported by your browser.');
      return;
    }

    setGeoError('');
    setIsLocating(true);

    navigator.geolocation.getCurrentPosition(
      (position) => {
        setIsLocating(false);
        const nextLat = toFixedCoord(position.coords.latitude);
        const nextLng = toFixedCoord(position.coords.longitude);
        if (nextLat !== null && nextLng !== null) {
          onChange?.(nextLat, nextLng);
          if (mapRef.current) {
            mapRef.current.setView([nextLat, nextLng], 16);
          }
        } else {
          setGeoError('Received invalid coordinates from your device.');
        }
      },
      (err) => {
        setIsLocating(false);
        if (err.code === 1) {
          setGeoError(
            'Location permission was denied. Please allow location access or click on the map to pin your address.'
          );
        } else if (err.code === 2) {
          setGeoError(
            'Your current location is unavailable. Please check device location settings or click on the map.'
          );
        } else if (err.code === 3) {
          setGeoError('Location request timed out. Please try again or pin your address on the map.');
        } else {
          setGeoError(err.message || 'Unable to retrieve your current location.');
        }
      },
      {
        enableHighAccuracy: true,
        timeout: 10000,
        maximumAge: 0,
      }
    );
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
