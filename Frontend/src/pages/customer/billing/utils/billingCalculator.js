import { calculateLineAmount, round2 } from './quantityCalculator';

/**
 * Computes the POS bill summary from current cart items, optional tax config, and payment inputs.
 * Note: Catalog prices in ARPPB Customer Marketplace are net/tax-inclusive unless a product-level
 * taxRate > 0 is provided by the backend. Never hardcodes a universal 5% GST.
 */
export function calculatePosBillSummary(items = [], { paidAmountInput = null, paymentMode = 'Full' } = {}) {
  let subtotal = 0;
  let totalTax = 0;
  let totalDiscount = 0;

  const computedItems = items.map((item) => {
    const unitPrice = Number(item.price ?? item.unitPrice ?? 0);
    const nativeQty = Number(item.nativeQuantity ?? item.quantity ?? 0);
    const lineSubtotal = calculateLineAmount(nativeQty, unitPrice);
    const taxRate = Number(item.taxRate ?? item.gstRate ?? 0);
    const lineTax = taxRate > 0 ? round2((lineSubtotal * taxRate) / 100) : 0;
    const lineDiscount = Number(item.discount ?? 0);
    const lineTotal = round2(Math.max(0, lineSubtotal + lineTax - lineDiscount));

    subtotal += lineSubtotal;
    totalTax += lineTax;
    totalDiscount += lineDiscount;

    return {
      ...item,
      lineSubtotal,
      lineTax,
      lineDiscount,
      lineTotal,
    };
  });

  subtotal = round2(subtotal);
  totalTax = round2(totalTax);
  totalDiscount = round2(totalDiscount);
  const taxableAmount = round2(Math.max(0, subtotal - totalDiscount));
  const grandTotal = round2(Math.max(0, taxableAmount + totalTax));

  let amountPaid = grandTotal;
  if (paymentMode === 'Partial' && paidAmountInput !== null && paidAmountInput !== '') {
    const parsed = round2(Number(paidAmountInput));
    amountPaid = Number.isFinite(parsed) && parsed > 0 ? Math.min(grandTotal, parsed) : 0;
  }

  const remainingAmount = round2(Math.max(0, grandTotal - amountPaid));

  return {
    items: computedItems,
    itemCount: computedItems.length,
    subtotal,
    discount: totalDiscount,
    taxableAmount,
    gstAmount: totalTax,
    grandTotal,
    amountPaid,
    remainingAmount,
  };
}

/**
 * Classifies marketplace products as Raw or Finished based on existing portal source/category.
 */
export function inferProductType(product = {}) {
  if (product.productType === 'Raw' || product.productType === 'Finished') {
    return product.productType;
  }
  const sellerType = String(product.sellerType || '').toLowerCase();
  if (sellerType === 'farmer' || sellerType === 'middleman') {
    return 'Raw';
  }
  return 'Finished';
}
