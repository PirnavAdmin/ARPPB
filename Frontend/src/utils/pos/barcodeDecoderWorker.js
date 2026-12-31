import { decodeFromRgba } from './barcodeDecoderCore';

self.onmessage = (event) => {
  const { id, buffer, width, height, options } = event.data || {};
  if (!buffer || !width || !height) {
    self.postMessage({ id, result: null, guidance: null, elapsedMs: 0 });
    return;
  }

  try {
    const rgba = new Uint8ClampedArray(buffer);
    const outcome = decodeFromRgba(rgba, width, height, options);
    self.postMessage({
      id,
      result: outcome.result,
      guidance: outcome.guidance,
      metrics: outcome.metrics,
      elapsedMs: outcome.elapsedMs,
    });
  } catch (err) {
    self.postMessage({
      id,
      result: null,
      guidance: null,
      error: err?.message || 'Decoder error',
      elapsedMs: 0,
    });
  }
};
