import L from 'leaflet';

export const COARSE_ACCURACY_THRESHOLD_METERS = 1500;

export function toFixedCoord(val) {
  const num = Number(val);
  return Number.isFinite(num) ? Number(num.toFixed(7)) : null;
}

export function formatAccuracyLabel(accuracyMeters) {
  const acc = Number(accuracyMeters);
  if (!Number.isFinite(acc) || acc <= 0) return '';
  if (acc >= 1000) {
    return `±${(acc / 1000).toFixed(acc >= 10000 ? 0 : 1)} km`;
  }
  return `±${Math.round(acc)} m`;
}

/**
 * Watches browser geolocation briefly to pick the most accurate fix
 * instead of accepting a stale/coarse initial IP reading immediately.
 */
export function detectRefinedBrowserLocation({
  targetAccuracyMeters = 80,
  maxWaitMs = 4000,
  timeoutMs = 12000,
} = {}) {
  return new Promise((resolve, reject) => {
    if (typeof window === 'undefined' || !('geolocation' in navigator)) {
      reject(Object.assign(new Error('Geolocation not supported'), { code: 0 }));
      return;
    }

    let watchId = null;
    let settleTimer = null;
    let finished = false;
    let bestPos = null;

    const cleanup = () => {
      if (settleTimer !== null) {
        clearTimeout(settleTimer);
        settleTimer = null;
      }
      if (watchId !== null) {
        try {
          navigator.geolocation.clearWatch(watchId);
        } catch {
          // Ignore clearWatch errors
        }
        watchId = null;
      }
    };

    const finishWithPosition = (pos) => {
      if (finished) return;
      finished = true;
      cleanup();

      const lat = toFixedCoord(pos?.coords?.latitude);
      const lng = toFixedCoord(pos?.coords?.longitude);
      const rawAcc = Number(pos?.coords?.accuracy);
      const accuracy = Number.isFinite(rawAcc) && rawAcc > 0 ? rawAcc : null;

      if (lat === null || lng === null || (lat === 0 && lng === 0)) {
        reject(Object.assign(new Error('Invalid coordinates returned'), { code: 2 }));
        return;
      }

      resolve({
        lat,
        lng,
        accuracy,
        isCoarse: accuracy !== null && accuracy > COARSE_ACCURACY_THRESHOLD_METERS,
      });
    };

    const finishWithError = (err) => {
      if (finished) return;
      if (bestPos) {
        finishWithPosition(bestPos);
        return;
      }
      finished = true;
      cleanup();
      reject(err);
    };

    const geoOptions = {
      enableHighAccuracy: true,
      timeout: timeoutMs,
      maximumAge: 0,
    };

    settleTimer = setTimeout(() => {
      if (bestPos) {
        finishWithPosition(bestPos);
      }
    }, maxWaitMs);

    if (typeof navigator.geolocation.watchPosition === 'function') {
      watchId = navigator.geolocation.watchPosition(
        (pos) => {
          const lat = toFixedCoord(pos?.coords?.latitude);
          const lng = toFixedCoord(pos?.coords?.longitude);
          if (lat === null || lng === null || (lat === 0 && lng === 0)) return;

          const curAcc = Number(pos?.coords?.accuracy);
          const prevAcc = Number(bestPos?.coords?.accuracy);
          if (
            !bestPos ||
            (Number.isFinite(curAcc) && (!Number.isFinite(prevAcc) || curAcc < prevAcc))
          ) {
            bestPos = pos;
          }

          if (Number.isFinite(curAcc) && curAcc <= targetAccuracyMeters) {
            finishWithPosition(bestPos);
          }
        },
        (err) => {
          finishWithError(err);
        },
        geoOptions
      );
    } else {
      navigator.geolocation.getCurrentPosition(
        (pos) => finishWithPosition(pos),
        (err) => finishWithError(err),
        geoOptions
      );
    }
  });
}

/**
 * Attaches a Leaflet tile layer and automatically falls back to CartoDB Voyager
 * if standard OpenStreetMap tiles fail to load in the user's network.
 */
export function attachTileLayerWithFallback(
  map,
  { mapView = 'standard', currentLayerRef = null, onTileLoad, onTileError } = {}
) {
  if (!map) return null;

  if (currentLayerRef?.current) {
    map.removeLayer(currentLayerRef.current);
    currentLayerRef.current = null;
  }

  const primaryUrl =
    mapView === 'satellite'
      ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
      : 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
  const primaryAttribution =
    mapView === 'satellite'
      ? 'Tiles &copy; Esri'
      : '&copy; OpenStreetMap contributors';

  let failedCount = 0;
  let switchedToFallback = false;

  const layer = L.tileLayer(primaryUrl, {
    attribution: primaryAttribution,
    maxZoom: 19,
  });

  layer.on('load', () => {
    onTileLoad?.();
  });

  layer.on('tileerror', () => {
    failedCount += 1;
    if (mapView === 'standard' && !switchedToFallback && failedCount >= 3 && currentLayerRef) {
      switchedToFallback = true;
      map.removeLayer(layer);
      const fallbackLayer = L.tileLayer(
        'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png',
        {
          attribution: '&copy; OpenStreetMap contributors &copy; CARTO',
          subdomains: 'abcd',
          maxZoom: 19,
        }
      );
      fallbackLayer.on('load', () => onTileLoad?.());
      fallbackLayer.on('tileerror', () => onTileError?.());
      fallbackLayer.addTo(map);
      currentLayerRef.current = fallbackLayer;
      return;
    }
    if (switchedToFallback || mapView === 'satellite' || failedCount >= 3) {
      onTileError?.();
    }
  });

  layer.addTo(map);
  if (currentLayerRef) {
    currentLayerRef.current = layer;
  }
  return layer;
}
