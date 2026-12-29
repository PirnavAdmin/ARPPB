/**
 * POS Quantity & Unit Conversion Calculator
 * Supports weight-based billing from 50 grams onwards, as well as volume and piece units.
 */

const WEIGHT_TO_KG = {
  g: 0.001,
  gm: 0.001,
  gms: 0.001,
  gram: 0.001,
  grams: 0.001,
  kg: 1,
  kgs: 1,
  kilogram: 1,
  kilograms: 1,
  qtl: 100,
  quintal: 100,
  quintals: 100,
  ton: 1000,
  tons: 1000,
  tonne: 1000,
  tonnes: 1000,
  mt: 1000,
};

export function round2(value) {
  const num = Number(value);
  if (!Number.isFinite(num)) return 0;
  return Math.round((num + Number.EPSILON) * 100) / 100;
}

export function round4(value) {
  const num = Number(value);
  if (!Number.isFinite(num)) return 0;
  return Math.round((num + Number.EPSILON) * 10000) / 10000;
}

export function normalizeUnitKey(unit = '') {
  return String(unit || '').trim().toLowerCase();
}

export function isWeightUnit(unit = '') {
  return Object.prototype.hasOwnProperty.call(WEIGHT_TO_KG, normalizeUnitKey(unit));
}

export function getKgFactor(unit = '') {
  return WEIGHT_TO_KG[normalizeUnitKey(unit)] ?? null;
}

/**
 * Returns the minimum orderable quantity in the product's native unit.
 * For weight-based products: 50 grams converted into the product's native unit.
 */
export function getMinNativeQuantity(productUnit = 'Kg') {
  const factor = getKgFactor(productUnit);
  if (factor !== null) {
    // 50 grams = 0.05 kg
    return 0.05 / factor;
  }
  return 1;
}

/**
 * Converts a display quantity (e.g., 250 in 'g') to the product's native unit (e.g., 0.25 in 'Kg').
 */
export function toNativeQuantity(displayQty, inputUnit, productUnit) {
  const qty = Number(displayQty);
  if (!Number.isFinite(qty)) return 0;
  const inFactor = getKgFactor(inputUnit);
  const prodFactor = getKgFactor(productUnit);
  if (inFactor !== null && prodFactor !== null) {
    return (qty * inFactor) / prodFactor;
  }
  return qty;
}

/**
 * Converts a product's native quantity (e.g., 0.25 'Kg') to a display unit (e.g., 250 'g').
 */
export function fromNativeQuantity(nativeQty, productUnit, targetUnit) {
  const qty = Number(nativeQty);
  if (!Number.isFinite(qty)) return 0;
  const prodFactor = getKgFactor(productUnit);
  const targetFactor = getKgFactor(targetUnit);
  if (prodFactor !== null && targetFactor !== null) {
    return (qty * prodFactor) / targetFactor;
  }
  return qty;
}

/**
 * Formats a native quantity nicely for display (showing grams when < 1 kg for weight products).
 */
export function formatQuantityDisplay(nativeQty, productUnit = 'Kg') {
  const qty = Number(nativeQty) || 0;
  const factor = getKgFactor(productUnit);
  if (factor !== null) {
    const kg = qty * factor;
    if (kg > 0 && kg < 1) {
      const grams = Math.round(kg * 1000);
      return `${grams} g`;
    }
    return `${Number(qty.toFixed(4))} ${productUnit}`;
  }
  return `${Number(qty.toFixed(3))} ${productUnit}`;
}

/**
 * Validates a native quantity against 50g minimum (for weight units) and actual available stock.
 */
export function validatePosQuantity(nativeQty, product) {
  const qty = Number(nativeQty);
  const avail = Number(product?.availableQuantity ?? 0);
  const unit = product?.unit || 'Kg';

  if (!Number.isFinite(qty) || qty <= 0) {
    return { valid: false, error: 'Quantity must be greater than zero.' };
  }

  if (avail <= 0) {
    return { valid: false, error: 'This product is currently out of stock.' };
  }

  const factor = getKgFactor(unit);
  if (factor !== null) {
    const grams = qty * factor * 1000;
    if (grams + 1e-6 < 50) {
      return {
        valid: false,
        error: 'Minimum quantity for weight-based products is 50 grams.',
      };
    }
  }

  if (qty - 1e-6 > avail) {
    return {
      valid: false,
      error: `Quantity exceeds available stock (${avail} ${unit}).`,
    };
  }

  return { valid: true, error: '' };
}

/**
 * Calculates line item amount accurately from native quantity and unit price.
 */
export function calculateLineAmount(nativeQty, unitPrice) {
  const qty = Number(nativeQty) || 0;
  const price = Number(unitPrice) || 0;
  return round2(qty * price);
}
