import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import markerIcon2x from 'leaflet/dist/images/marker-icon-2x.png';
import markerIcon from 'leaflet/dist/images/marker-icon.png';
import markerShadow from 'leaflet/dist/images/marker-shadow.png';
import { LocateFixed, MapPin, Loader2, AlertCircle, X } from 'lucide-react';
import { toast } from 'sonner';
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
  onLocationResolved,
}) {
  const containerRef = useRef(null);
  const mapRef = useRef(null);
  const markerRef = useRef(null);
  const onResolvedRef = useRef(onLocationResolved);
  const geocodeRequestRef = useRef(0);

  useEffect(() => {
    onResolvedRef.current = onLocationResolved;
  }, [onLocationResolved]);

  const [isLocating, setIsLocating] = useState(false);
  const [geoError, setGeoError] = useState('');
  const [mapError, setMapError] = useState('');
  const [mapView, setMapView] = useState('standard');
  const tileLayerRef = useRef(null);

  const hasCoords =
    latitude !== null &&
    latitude !== undefined &&
    latitude !== '' &&
    longitude !== null &&
    longitude !== undefined &&
    longitude !== '' &&
    Number.isFinite(Number(latitude)) &&
    Number.isFinite(Number(longitude));

  const reverseGeocode = async (nextLat, nextLng) => {
    const requestId = ++geocodeRequestRef.current;
    onResolvedRef.current?.(nextLat, nextLng, null);

    try {
      const response = await api.get(`/api/v1/${portal}/location/reverse-geocode`, {
        params: { lat: nextLat, lng: nextLng },
      });
      if (requestId !== geocodeRequestRef.current) return false;

      const data = response?.data?.success ? response.data.data : null;
      if (!data) {
        setGeoError(
          'Location detected, but reverse geocoding returned no address details. Please enter address fields manually.'
        );
        return false;
      }

      const resolved = {
        address: data.address || '',
        district: data.district || '',
        state: data.state || '',
        pinCode: String(data.pinCode || '').replace(/\D/g, '').slice(0, 6),
        latitude: nextLat,
        longitude: nextLng,
      };

      const hasAnyField = Boolean(
        resolved.address || resolved.district || resolved.state || resolved.pinCode
      );

      if (!hasAnyField) {
        setGeoError(
          'Location detected, but reverse geocoding returned no address details. Please enter address fields manually.'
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
          ? 'Please sign in again to look up this address.'
          : 'Coordinates captured, but address lookup failed. You can edit the address fields manually.'
      );
      return false;
    }
  };

  useEffect(() => {
    const el = containerRef.current;
    if (!el || mapRef.current) return undefined;

    let map;
    try {
      map = L.map(el, {
        center: hasCoords ? [Number(latitude), Number(longitude)] : [20.5937, 78.9629],
        zoom: hasCoords ? 18 : 4,
        scrollWheelZoom: true,
      });

      const tiles = L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '&copy; OpenStreetMap contributors',
        maxZoom: 19,
      });
      tileLayerRef.current = tiles;

      tiles.on('tileerror', () => {
        setMapError('Map tiles could not be loaded. You can still use GPS or enter address manually.');
      });
      tiles.on('load', () => {
        setMapError('');
      });
      tiles.addTo(map);

      map.on('click', (e) => {
        if (disabled) return;
        const clickedLat = toFixedCoord(e.latlng.lat);
        const clickedLng = toFixedCoord(e.latlng.lng);
        if (clickedLat !== null && clickedLng !== null) {
          setGeoError('');
          reverseGeocode(clickedLat, clickedLng);
        }
      });

      mapRef.current = map;
      setTimeout(() => map.invalidateSize(), 150);
    } catch {
      setMapError('Interactive map failed to initialize.');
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
    if (tileLayerRef.current) {
      map.removeLayer(tileLayerRef.current);
    }
    const url =
      mapView === 'satellite'
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        : 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
    const attribution =
      mapView === 'satellite'
        ? 'Tiles &copy; Esri'
        : '&copy; OpenStreetMap contributors';
    const nextTiles = L.tileLayer(url, { attribution, maxZoom: 19 });
    nextTiles.on('tileerror', () => {
      setMapError('Map tiles could not be loaded. You can still use GPS or enter address manually.');
    });
    nextTiles.on('load', () => {
      setMapError('');
    });
    nextTiles.addTo(map);
    tileLayerRef.current = nextTiles;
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
          const pos = marker.getLatLng();
          const nextLat = toFixedCoord(pos.lat);
          const nextLng = toFixedCoord(pos.lng);
          if (nextLat !== null && nextLng !== null) {
            setGeoError('');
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
      map.setView([latNum, lngNum], Math.max(map.getZoom(), 15), { animate: true });
    } else if (markerRef.current) {
      markerRef.current.remove();
      markerRef.current = null;
    }
  }, [latitude, longitude, hasCoords, disabled]);

  const handleUseCurrentLocation = () => {
    if (disabled || isLocating) return;
    setGeoError('');

    if (typeof window === 'undefined' || !('geolocation' in navigator)) {
      setGeoError('GPS location is not supported by this browser. Please enter your address manually.');
      return;
    }

    if (window.isSecureContext === false && window.location.hostname !== 'localhost' && window.location.hostname !== '127.0.0.1') {
      setGeoError('Live GPS requires a secure (HTTPS) connection. Please enter your address manually.');
      return;
    }

    setIsLocating(true);
    navigator.geolocation.getCurrentPosition(
      async (position) => {
        const nextLat = toFixedCoord(position.coords.latitude);
        const nextLng = toFixedCoord(position.coords.longitude);
        if (nextLat !== null && nextLng !== null) {
          const ok = await reverseGeocode(nextLat, nextLng);
          if (ok) {
            toast.success('Live GPS location detected and address populated.');
          }
        }
        setIsLocating(false);
      },
      (err) => {
        setIsLocating(false);
        if (err.code === 1) {
          setGeoError('Location permission denied. Please allow GPS access or enter your address manually.');
        } else if (err.code === 2) {
          setGeoError('Current location is unavailable. Existing address details were preserved.');
        } else if (err.code === 3) {
          setGeoError('GPS location request timed out. Please retry or enter your address manually.');
        } else {
          setGeoError('Unable to detect GPS location. Please enter your address manually.');
        }
      },
      {
        enableHighAccuracy: true,
        timeout: 12000,
        maximumAge: 0,
      }
    );
  };

  return (
    <div className="space-y-2.5 rounded-xl border border-slate-200 bg-slate-50/70 p-3.5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-xs font-semibold text-slate-700">
          <MapPin className="w-4 h-4 text-[#0F766E]" />
          <span>Live GPS Location &amp; Map Pin</span>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <button
            type="button"
            onClick={handleToggleMapView}
            disabled={disabled}
            className="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg text-xs font-semibold bg-white text-slate-700 border border-slate-300 hover:bg-slate-100 disabled:opacity-50 transition-colors cursor-pointer"
          >
            <span>{mapView === 'satellite' ? 'Standard Map' : 'Satellite View'}</span>
          </button>

          <button
            type="button"
            onClick={handleUseCurrentLocation}
          disabled={disabled || isLocating}
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 transition-colors cursor-pointer"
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

      {geoError && (
        <div className="flex items-start justify-between gap-2 p-2.5 rounded-lg bg-amber-50 border border-amber-200 text-amber-800 text-xs">
          <div className="flex items-start gap-2">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{geoError}</span>
          </div>
          <button
            type="button"
            onClick={() => setGeoError('')}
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
        className="w-full h-52 rounded-lg border border-slate-200 overflow-hidden bg-slate-100 z-0"
      />

      <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] text-slate-500">
        <span>
          {disabled
            ? 'Click Edit Profile to adjust the map pin or detect GPS location.'
            : 'Click on the map or drag the marker to adjust coordinates manually.'}
        </span>
        <span className="font-mono font-medium text-slate-700">
          {hasCoords
            ? `Lat: ${Number(latitude).toFixed(6)}, Lng: ${Number(longitude).toFixed(6)}`
            : 'Lat: — , Lng: —'}
        </span>
      </div>
    </div>
  );
}

