import {
  BarcodeFormat,
  BinaryBitmap,
  DecodeHintType,
  GlobalHistogramBinarizer,
  HybridBinarizer,
  MultiFormatOneDReader,
  RGBLuminanceSource,
} from '@zxing/library';

export const SUPPORTED_FORMATS = [
  BarcodeFormat.EAN_13,
  BarcodeFormat.EAN_8,
  BarcodeFormat.UPC_A,
  BarcodeFormat.UPC_E,
  BarcodeFormat.CODE_128,
  BarcodeFormat.CODE_39,
  BarcodeFormat.ITF,
];

const FORMAT_NAMES = new Map([
  [BarcodeFormat.EAN_13, 'EAN_13'],
  [BarcodeFormat.EAN_8, 'EAN_8'],
  [BarcodeFormat.UPC_A, 'UPC_A'],
  [BarcodeFormat.UPC_E, 'UPC_E'],
  [BarcodeFormat.CODE_128, 'CODE_128'],
  [BarcodeFormat.CODE_39, 'CODE_39'],
  [BarcodeFormat.ITF, 'ITF'],
]);

const PRIMARY_DIAGONALS = [45, 135];
const SWEEP_ANGLES = [15, 30, 60, 75, 105, 120, 150, 165];

function nowMs() {
  if (typeof performance !== 'undefined' && typeof performance.now === 'function') {
    return performance.now();
  }
  return Date.now();
}

export function createReader(formats = SUPPORTED_FORMATS) {
  const fastHints = new Map();
  fastHints.set(DecodeHintType.POSSIBLE_FORMATS, formats);

  const hardHints = new Map();
  hardHints.set(DecodeHintType.POSSIBLE_FORMATS, formats);
  hardHints.set(DecodeHintType.TRY_HARDER, true);

  // Use MultiFormatOneDReader directly to avoid MultiFormatReader@0.23's
  // noisy console.warn on normal NotFoundException misses during multi-angle search.
  // Keep both a fast-row reader (up to 15 rows, ~1-3ms) and a thorough TRY_HARDER reader.
  const fastReader = new MultiFormatOneDReader(fastHints);
  const hardReader = new MultiFormatOneDReader(hardHints);
  return { fastReader, hardReader, fastHints, hardHints };
}

const defaultReader = createReader();

export function getFormatName(format) {
  return FORMAT_NAMES.get(format) || String(format ?? 'UNKNOWN');
}

function isMod10Valid(digits) {
  let sum = 0;
  const len = digits.length;
  for (let i = len - 2; i >= 0; i -= 1) {
    const d = digits.charCodeAt(i) - 48;
    const fromRight = len - 2 - i;
    sum += fromRight % 2 === 0 ? d * 3 : d;
  }
  const check = (10 - (sum % 10)) % 10;
  return check === digits.charCodeAt(len - 1) - 48;
}

/**
 * Validates decoded barcode value and preserves leading zeros.
 * Never guesses or modifies digits.
 */
export function validateBarcodeValue(rawText, formatName) {
  const text = String(rawText ?? '').trim();
  if (!text) return false;

  if (formatName === 'EAN_13') {
    return /^\d{13}$/.test(text) && isMod10Valid(text);
  }
  if (formatName === 'EAN_8') {
    return /^\d{8}$/.test(text) && isMod10Valid(text);
  }
  if (formatName === 'UPC_A') {
    return /^\d{12}$/.test(text) && isMod10Valid(text);
  }
  if (formatName === 'UPC_E') {
    return /^[01]\d{7}$/.test(text);
  }
  if (formatName === 'ITF') {
    return /^\d{4,}$/.test(text) && text.length % 2 === 0;
  }
  if (formatName === 'CODE_128' || formatName === 'CODE_39') {
    return text.length >= 2;
  }
  return text.length >= 1;
}

/**
 * Converts RGBA image buffer into grayscale Uint8ClampedArray and computes basic quality metrics.
 */
export function rgbaToGrayscaleAndMetrics(rgba, width, height) {
  const count = width * height;
  const gray = new Uint8ClampedArray(count);
  let sum = 0;
  let sumSq = 0;
  let glareCount = 0;
  let darkCount = 0;

  for (let i = 0, p = 0; i < count; i += 1, p += 4) {
    const g = (77 * rgba[p] + 150 * rgba[p + 1] + 29 * rgba[p + 2]) >> 8;
    gray[i] = g;
    sum += g;
    sumSq += g * g;
    if (g >= 248) glareCount += 1;
    else if (g <= 25) darkCount += 1;
  }

  const meanBrightness = count > 0 ? sum / count : 0;
  const variance = count > 0 ? Math.max(0, sumSq / count - meanBrightness * meanBrightness) : 0;
  const contrastStd = Math.sqrt(variance);

  return {
    gray,
    metrics: {
      meanBrightness: Number(meanBrightness.toFixed(1)),
      contrastStd: Number(contrastStd.toFixed(1)),
      glareRatio: count > 0 ? Number((glareCount / count).toFixed(3)) : 0,
      darkRatio: count > 0 ? Number((darkCount / count).toFixed(3)) : 0,
    },
  };
}

export function buildQualityGuidance(metrics) {
  if (!metrics) return 'Keep the barcode inside the frame';
  if (metrics.meanBrightness < 55) return 'Improve lighting';
  if (metrics.glareRatio > 0.35 && metrics.contrastStd < 55) return 'Avoid reflections';
  if (metrics.contrastStd < 22) return 'Move slightly closer or improve lighting';
  if (metrics.darkRatio > 0.65) return 'Improve lighting';
  return 'Hold steady briefly and keep barcode inside the frame';
}

/**
 * Lossless 90-degree clockwise rotation (covers both 90° and 270° with ZXing's bidirectional 1D scanlines).
 */
export function rotate90CW(src, width, height) {
  const out = new Uint8ClampedArray(width * height);
  for (let y = 0; y < height; y += 1) {
    const rowOff = y * width;
    const dstX = height - 1 - y;
    for (let x = 0; x < width; x += 1) {
      out[x * height + dstX] = src[rowOff + x];
    }
  }
  return { data: out, width: height, height: width };
}

/**
 * Rotates a grayscale buffer by `angleDeg` counter-clockwise (so a barcode tilted `angleDeg` CW
 * becomes horizontal 0°). Uses expanded bounding box with pure white (255) fill to preserve quiet zones.
 */
export function rotateGrayscale(src, width, height, angleDeg) {
  const norm = ((angleDeg % 360) + 360) % 360;
  if (norm === 0) return { data: src, width, height };
  if (norm === 90) return rotate90CW(src, width, height);

  // Rotate image by -angleDeg in screen coordinates (y-down) so +angleDeg tilted bars align horizontally
  const rad = (-norm * Math.PI) / 180;
  const cos = Math.cos(rad);
  const sin = Math.sin(rad);

  const absCos = Math.abs(cos);
  const absSin = Math.abs(sin);
  const outW = Math.ceil(width * absCos + height * absSin);
  const outH = Math.ceil(width * absSin + height * absCos);

  const out = new Uint8ClampedArray(outW * outH);
  out.fill(255); // White background preserves barcode quiet zones on rotation corners

  const srcCx = (width - 1) * 0.5;
  const srcCy = (height - 1) * 0.5;
  const dstCx = (outW - 1) * 0.5;
  const dstCy = (outH - 1) * 0.5;

  // Inverse mapping: for each destination pixel, find source pixel via +angleDeg rotation
  const maxX = width - 1;
  const maxY = height - 1;

  for (let dy = 0; dy < outH; dy += 1) {
    const ry = dy - dstCy;
    const dstRow = dy * outW;
    // x_src = cos*rx + sin*ry + srcCx, y_src = -sin*rx + cos*ry + srcCy
    const baseSrcX = sin * ry + srcCx;
    const baseSrcY = cos * ry + srcCy;

    for (let dx = 0; dx < outW; dx += 1) {
      const rx = dx - dstCx;
      const sx = cos * rx + baseSrcX;
      const sy = -sin * rx + baseSrcY;

      if (sx >= 0 && sx < maxX && sy >= 0 && sy < maxY) {
        const x0 = sx | 0;
        const y0 = sy | 0;
        const fx = sx - x0;
        const fy = sy - y0;
        const row0 = y0 * width + x0;
        const row1 = row0 + width;
        const top = src[row0] + (src[row0 + 1] - src[row0]) * fx;
        const bot = src[row1] + (src[row1 + 1] - src[row1]) * fx;
        out[dstRow + dx] = (top + (bot - top) * fy + 0.5) | 0;
      } else if (sx >= -0.5 && sx <= maxX + 0.5 && sy >= -0.5 && sy <= maxY + 0.5) {
        const nx = sx < 0 ? 0 : sx > maxX ? maxX : (sx + 0.5) | 0;
        const ny = sy < 0 ? 0 : sy > maxY ? maxY : (sy + 0.5) | 0;
        out[dstRow + dx] = src[ny * width + nx];
      }
    }
  }

  return { data: out, width: outW, height: outH };
}

/**
 * Maps a point from a rotated buffer back into the original unrotated ROI coordinates.
 */
function mapPointBack(px, py, srcW, srcH, dstW, dstH, appliedRotateDeg) {
  const norm = ((appliedRotateDeg % 360) + 360) % 360;
  if (norm === 0) return { x: px, y: py };

  const srcCx = (srcW - 1) * 0.5;
  const srcCy = (srcH - 1) * 0.5;
  const dstCx = (dstW - 1) * 0.5;
  const dstCy = (dstH - 1) * 0.5;

  if (norm === 90) {
    // rotate90CW mapped (x, y) -> (srcH - 1 - y, x)
    return { x: py, y: srcH - 1 - px };
  }

  const rad = (-norm * Math.PI) / 180;
  const cos = Math.cos(rad);
  const sin = Math.sin(rad);
  const rx = px - dstCx;
  const ry = py - dstCy;
  return {
    x: cos * rx + sin * ry + srcCx,
    y: -sin * rx + cos * ry + srcCy,
  };
}

/**
 * Estimates top dominant barcode scanline orientations (0°–179°) using a downsampled
 * Sobel gradient energy histogram. Parallel barcode bars create a sharp spike along
 * the gradient direction perpendicular to the bars.
 */
export function estimateDominantAngles(gray, width, height, maxAngles = 3) {
  const maxSide = 180;
  const step = Math.max(1, Math.floor(Math.max(width, height) / maxSide));
  const sw = Math.floor(width / step);
  const sh = Math.floor(height / step);
  if (sw < 16 || sh < 16) return [];

  const small = new Uint8ClampedArray(sw * sh);
  for (let y = 0; y < sh; y += 1) {
    const sy = y * step * width;
    const dy = y * sw;
    for (let x = 0; x < sw; x += 1) {
      small[dy + x] = gray[sy + x * step];
    }
  }

  // 180-bin gradient energy histogram (1° resolution, mod 180°)
  const hist = new Float64Array(180);
  const radToDeg = 180 / Math.PI;
  const magThresholdSq = 28 * 28;

  for (let y = 1; y < sh - 1; y += 1) {
    const r0 = (y - 1) * sw;
    const r1 = y * sw;
    const r2 = (y + 1) * sw;

    for (let x = 1; x < sw - 1; x += 1) {
      const p00 = small[r0 + x - 1];
      const p01 = small[r0 + x];
      const p02 = small[r0 + x + 1];
      const p10 = small[r1 + x - 1];
      const p12 = small[r1 + x + 1];
      const p20 = small[r2 + x - 1];
      const p21 = small[r2 + x];
      const p22 = small[r2 + x + 1];

      const gx = -p00 + p02 - 2 * p10 + 2 * p12 - p20 + p22;
      const gy = -p00 - 2 * p01 - p02 + p20 + 2 * p21 + p22;
      const magSq = gx * gx + gy * gy;

      if (magSq < magThresholdSq) continue;

      let deg = Math.atan2(gy, gx) * radToDeg;
      if (deg < 0) deg += 180;
      const bin = ((deg + 0.5) | 0) % 180;
      hist[bin] += magSq;
    }
  }

  // Smooth circularly with a 5-tap Gaussian-like kernel [1, 2, 4, 2, 1]
  const smooth = new Float64Array(180);
  for (let i = 0; i < 180; i += 1) {
    smooth[i] =
      hist[(i + 178) % 180] +
      2 * hist[(i + 179) % 180] +
      4 * hist[i] +
      2 * hist[(i + 1) % 180] +
      hist[(i + 2) % 180];
  }

  const picked = [];
  for (let k = 0; k < maxAngles; k += 1) {
    let bestBin = -1;
    let bestVal = 0;
    for (let i = 0; i < 180; i += 1) {
      if (smooth[i] <= bestVal) continue;
      const tooClose = picked.some((p) => {
        const diff = Math.abs(p - i);
        return Math.min(diff, 180 - diff) < 12;
      });
      if (!tooClose) {
        bestVal = smooth[i];
        bestBin = i;
      }
    }
    if (bestBin < 0 || bestVal <= 0) break;

    // Refine peak with circular energy-weighted centroid (±2°)
    let weighted = 0;
    let weightSum = 0;
    for (let d = -2; d <= 2; d += 1) {
      const idx = (bestBin + d + 180) % 180;
      const w = smooth[idx];
      weighted += d * w;
      weightSum += w;
    }
    const refined = weightSum > 0 ? (bestBin + weighted / weightSum + 180) % 180 : bestBin;
    picked.push(Math.round(refined) % 180);
  }

  return picked;
}

/**
 * Percentile linear contrast stretch for low-contrast / dim / washed-out frames.
 */
export function enhanceContrastStretch(gray) {
  const hist = new Uint32Array(256);
  const len = gray.length;
  for (let i = 0; i < len; i += 1) hist[gray[i]] += 1;

  const lowTarget = len * 0.02;
  const highTarget = len * 0.98;
  let acc = 0;
  let low = 0;
  let high = 255;

  for (let i = 0; i < 256; i += 1) {
    acc += hist[i];
    if (acc >= lowTarget) {
      low = i;
      break;
    }
  }
  acc = 0;
  for (let i = 255; i >= 0; i -= 1) {
    acc += hist[i];
    if (acc >= len - highTarget) {
      high = i;
      break;
    }
  }

  const range = high - low;
  if (range < 10) return gray;

  const out = new Uint8ClampedArray(len);
  const scale = 255 / range;
  for (let i = 0; i < len; i += 1) {
    const v = (gray[i] - low) * scale;
    out[i] = v < 0 ? 0 : v > 255 ? 255 : (v + 0.5) | 0;
  }
  return out;
}

/**
 * Mild 3x3 sharpening kernel to recover soft webcam focus without breaking narrow modules.
 */
export function sharpenMild(gray, width, height) {
  const out = new Uint8ClampedArray(gray.length);
  out.set(gray);
  for (let y = 1; y < height - 1; y += 1) {
    const r0 = (y - 1) * width;
    const r1 = y * width;
    const r2 = (y + 1) * width;
    for (let x = 1; x < width - 1; x += 1) {
      const c = gray[r1 + x] * 5 - gray[r0 + x] - gray[r2 + x] - gray[r1 + x - 1] - gray[r1 + x + 1];
      out[r1 + x] = c < 0 ? 0 : c > 255 ? 255 : c;
    }
  }
  return out;
}

export function invertGrayscale(gray) {
  const out = new Uint8ClampedArray(gray.length);
  for (let i = 0; i < gray.length; i += 1) {
    out[i] = 255 - gray[i];
  }
  return out;
}

function tryDecodeGrayscale(gray, width, height, reader, { useHard = false, useGlobalFallback = true } = {}) {
  const source = new RGBLuminanceSource(gray, width, height);
  const oneDReader = useHard ? reader.hardReader : reader.fastReader;
  const hints = useHard ? reader.hardHints : reader.fastHints;

  // Pass 1: HybridBinarizer (best for uneven lighting / shadows)
  try {
    const res = oneDReader.decode(new BinaryBitmap(new HybridBinarizer(source)), hints);
    if (res) {
      const format = getFormatName(res.getBarcodeFormat());
      const text = res.getText();
      if (validateBarcodeValue(text, format)) {
        return { raw: res, text: text.trim(), format, binarizer: 'hybrid' };
      }
    }
  } catch {
    // NotFound / Checksum / Format exceptions are normal during search
  }

  // Pass 2: GlobalHistogramBinarizer (faster & often cleaner on sharp or high-glare 1D bars)
  if (useGlobalFallback) {
    try {
      const res = oneDReader.decode(new BinaryBitmap(new GlobalHistogramBinarizer(source)), hints);
      if (res) {
        const format = getFormatName(res.getBarcodeFormat());
        const text = res.getText();
        if (validateBarcodeValue(text, format)) {
          return { raw: res, text: text.trim(), format, binarizer: 'global' };
        }
      }
    } catch {
      // Ignore miss
    }
  }

  return null;
}

function angularDistance180(a, b) {
  const diff = Math.abs((((a - b) % 180) + 180) % 180);
  return Math.min(diff, 180 - diff);
}

function formatSuccess(hit, angleDeg, variant, srcW, srcH, dstW, dstH, startMs) {
  const rawPoints = hit.raw.getResultPoints?.() || [];
  const points = rawPoints
    .filter((pt) => pt && Number.isFinite(pt.getX()) && Number.isFinite(pt.getY()))
    .map((pt) => mapPointBack(pt.getX(), pt.getY(), srcW, srcH, dstW, dstH, angleDeg));

  return {
    text: hit.text,
    format: hit.format,
    angle: ((angleDeg % 360) + 360) % 360,
    variant,
    binarizer: hit.binarizer,
    points,
    elapsedMs: Number((nowMs() - startMs).toFixed(2)),
  };
}

/**
 * Main 360-degree omnidirectional decoding pipeline on a grayscale buffer.
 * Works identically in Web Worker, browser main thread, and Node.js test harness.
 */
export function decodeFromGrayscale(gray, width, height, options = {}) {
  const startMs = nowMs();
  const reader = options.reader || defaultReader;
  const maxTimeMs = options.maxTimeMs || 0;
  const enablePreprocess = options.enablePreprocess !== false;
  const enableSweep = options.enableSweep !== false;
  const metrics = options.metrics || null;

  const isTimedOut = () => maxTimeMs > 0 && nowMs() - startMs > maxTimeMs;

  const triedAngles = [];
  const markTried = (angle) => {
    triedAngles.push(((angle % 180) + 180) % 180);
  };
  const wasTriedNear = (angle, tol = 3) => {
    return triedAngles.some((t) => angularDistance180(t, angle) <= tol);
  };

  // Cache rotated buffers so preprocessing fallback never re-rotates the same angle
  const rotatedCache = new Map();
  const getRotated = (angle) => {
    const key = ((angle % 180) + 180) % 180;
    if (rotatedCache.has(key)) return rotatedCache.get(key);
    const rot = key === 0 ? { data: gray, width, height } : rotateGrayscale(gray, width, height, key);
    rotatedCache.set(key, rot);
    return rot;
  };

  // Stage 0: Fast path 0° (covers 0° and 180°) — ~1-3ms
  markTried(0);
  let hit = tryDecodeGrayscale(gray, width, height, reader, { useHard: false, useGlobalFallback: true });
  if (hit) {
    return {
      result: formatSuccess(hit, 0, 'raw', width, height, width, height, startMs),
      metrics,
      guidance: null,
      elapsedMs: Number((nowMs() - startMs).toFixed(2)),
    };
  }

  // Stage 1: Lossless 90° transpose (covers 90° and 270°) — ~2-5ms
  if (!isTimedOut()) {
    markTried(90);
    const rot90 = getRotated(90);
    hit = tryDecodeGrayscale(rot90.data, rot90.width, rot90.height, reader, { useHard: false, useGlobalFallback: true });
    if (hit) {
      return {
        result: formatSuccess(hit, 90, 'raw', width, height, rot90.width, rot90.height, startMs),
        metrics,
        guidance: null,
        elapsedMs: Number((nowMs() - startMs).toFixed(2)),
      };
    }
  }

  // Stage 2: Automatic dominant barcode orientation via Sobel gradient energy histogram (<3ms estimator)
  const dominantAngles = isTimedOut() ? [] : estimateDominantAngles(gray, width, height, 3);
  for (const angle of dominantAngles) {
    if (isTimedOut()) break;
    if (wasTriedNear(angle, 3)) continue;
    markTried(angle);
    const rot = getRotated(angle);
    hit = tryDecodeGrayscale(rot.data, rot.width, rot.height, reader, { useHard: false, useGlobalFallback: true });
    if (hit) {
      return {
        result: formatSuccess(hit, angle, 'sobel-auto', width, height, rot.width, rot.height, startMs),
        metrics,
        guidance: null,
        elapsedMs: Number((nowMs() - startMs).toFixed(2)),
      };
    }
  }

  // Stage 3: Mandatory primary diagonals (45°/225° and 135°/315°)
  for (const angle of PRIMARY_DIAGONALS) {
    if (isTimedOut()) break;
    if (wasTriedNear(angle, 4)) continue;
    markTried(angle);
    const rot = getRotated(angle);
    hit = tryDecodeGrayscale(rot.data, rot.width, rot.height, reader, { useHard: false, useGlobalFallback: true });
    if (hit) {
      return {
        result: formatSuccess(hit, angle, 'diagonal', width, height, rot.width, rot.height, startMs),
        metrics,
        guidance: null,
        elapsedMs: Number((nowMs() - startMs).toFixed(2)),
      };
    }
  }

  // Stage 3b: Deep TRY_HARDER pass on top candidate angles (scans all rows)
  const candidateAngles = [0, 90, ...dominantAngles.slice(0, 2), ...PRIMARY_DIAGONALS]
    .filter((val, idx, arr) => arr.findIndex((x) => angularDistance180(x, val) < 4) === idx);

  for (const angle of candidateAngles) {
    if (isTimedOut()) break;
    const rot = getRotated(angle);
    hit = tryDecodeGrayscale(rot.data, rot.width, rot.height, reader, { useHard: true, useGlobalFallback: true });
    if (hit) {
      return {
        result: formatSuccess(hit, angle, 'try-harder', width, height, rot.width, rot.height, startMs),
        metrics,
        guidance: null,
        elapsedMs: Number((nowMs() - startMs).toFixed(2)),
      };
    }
  }

  // Stage 4: Adaptive preprocessing fallback (contrast stretch, mild sharpen, inverted)
  if (enablePreprocess && !isTimedOut()) {
    for (const angle of candidateAngles) {
      if (isTimedOut()) break;
      const rot = getRotated(angle);

      const stretched = enhanceContrastStretch(rot.data);
      if (stretched !== rot.data) {
        hit = tryDecodeGrayscale(stretched, rot.width, rot.height, reader, { useHard: false, useGlobalFallback: true });
        if (hit) {
          return {
            result: formatSuccess(hit, angle, 'contrast', width, height, rot.width, rot.height, startMs),
            metrics,
            guidance: null,
            elapsedMs: Number((nowMs() - startMs).toFixed(2)),
          };
        }
      }

      if (isTimedOut()) break;
      const sharpened = sharpenMild(rot.data, rot.width, rot.height);
      hit = tryDecodeGrayscale(sharpened, rot.width, rot.height, reader, { useHard: false, useGlobalFallback: false });
      if (hit) {
        return {
          result: formatSuccess(hit, angle, 'sharpen', width, height, rot.width, rot.height, startMs),
          metrics,
          guidance: null,
          elapsedMs: Number((nowMs() - startMs).toFixed(2)),
        };
      }

      if (isTimedOut()) break;
      const inverted = invertGrayscale(rot.data);
      hit = tryDecodeGrayscale(inverted, rot.width, rot.height, reader, { useHard: false, useGlobalFallback: true });
      if (hit) {
        return {
          result: formatSuccess(hit, angle, 'inverted', width, height, rot.width, rot.height, startMs),
          metrics,
          guidance: null,
          elapsedMs: Number((nowMs() - startMs).toFixed(2)),
        };
      }
    }
  }

  // Stage 5: Coarse 15-degree sweep fallback for challenging backgrounds / arbitrary angles
  if (enableSweep && !isTimedOut()) {
    for (const angle of SWEEP_ANGLES) {
      if (isTimedOut()) break;
      if (wasTriedNear(angle, 5)) continue;
      markTried(angle);
      const rot = getRotated(angle);
      hit = tryDecodeGrayscale(rot.data, rot.width, rot.height, reader, { useHard: false, useGlobalFallback: true });
      if (hit) {
        return {
          result: formatSuccess(hit, angle, 'sweep', width, height, rot.width, rot.height, startMs),
          metrics,
          guidance: null,
          elapsedMs: Number((nowMs() - startMs).toFixed(2)),
        };
      }
    }
  }

  return {
    result: null,
    metrics,
    guidance: buildQualityGuidance(metrics),
    elapsedMs: Number((nowMs() - startMs).toFixed(2)),
  };
}

/**
 * Convenience entry point for browser ImageData / RGBA pixel arrays.
 */
export function decodeFromRgba(rgba, width, height, options = {}) {
  const { gray, metrics } = rgbaToGrayscaleAndMetrics(rgba, width, height);
  return decodeFromGrayscale(gray, width, height, { ...options, metrics });
}
