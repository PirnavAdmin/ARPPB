/**
 * Centralized normalization & payment-state rules for Customer downloadable invoices.
 * Strictly reads existing order & Customer-authorized API data without inventing values.
 */

import dayjs from 'dayjs';
import {
  buildOrderPaymentLookupKey,
  fetchCustomerOrderPayments,
  formatPaymentMethodLabel,
  formatPaymentStatusLabel,
} from '../../../services/customer/customerPaymentService';

const VERIFIED_STATUS_TOKENS = new Set([
  'verified',
  'paid',
  'completed',
  'settled',
  'confirmed',
  'approved',
  'paid in full',
  'success',
]);

const PENDING_VERIFICATION_TOKENS = new Set([
  'pending verification',
  'pendingverification',
  'awaiting verification',
  'submitted',
  'under review',
  'in review',
]);

const REJECTED_TOKENS = new Set([
  'rejected',
  'failed',
  'declined',
  'cancelled',
  'canceled',
  'bounced',
]);

function normStatus(value = '') {
  return String(value || '')
    .trim()
    .toLowerCase()
    .replace(/[_-]+/g, ' ')
    .replace(/\s+/g, ' ');
}

function toFiniteNumber(val) {
  if (val === null || val === undefined || val === '') return null;
  const n = Number(val);
  return Number.isFinite(n) ? n : null;
}

export function roundMoney(val) {
  const n = Number(val || 0);
  if (!Number.isFinite(n)) return 0;
  return Math.round((n + Number.EPSILON) * 100) / 100;
}

export function formatInvoiceDate(dateInput) {
  if (!dateInput) return '—';
  const parsed = dayjs(dateInput);
  if (!parsed.isValid()) return '—';
  return parsed.format('DD MMM YYYY');
}

/**
 * Masks UTR / transaction references for privacy while keeping prefix/suffix recognizable.
 */
export function maskUtrNumber(rawUtr) {
  const clean = String(rawUtr || '').trim();
  if (!clean) return '';
  if (clean.length <= 4) return '•'.repeat(Math.max(2, clean.length));
  if (clean.length <= 8) return `${'•'.repeat(clean.length - 4)}${clean.slice(-4)}`;
  return `${clean.slice(0, 3)}${'•'.repeat(Math.min(6, clean.length - 7))}${clean.slice(-4)}`;
}

export function inferSellerType(order) {
  if (order?.sellerType) {
    const norm = String(order.sellerType).trim();
    if (['Farmer', 'Vendor', 'Middleman'].includes(norm)) return norm;
  }
  const code = String(order?.orderId || order?.id || '').trim().toUpperCase();
  if (code.startsWith('FS-')) return 'Farmer';
  if (code.startsWith('MM-')) return 'Middleman';
  return 'Vendor';
}

export function resolveInvoiceDocumentTitle(order) {
  const sellerType = inferSellerType(order).toLowerCase();
  const hasGstin = Boolean(String(order?.sellerGstin || order?.gstin || '').trim());
  const taxTotal =
    Number(order?.taxAmount || 0) +
    Number(order?.cgstAmount || 0) +
    Number(order?.sgstAmount || 0) +
    Number(order?.igstAmount || 0);
  const isVerifiedExempt =
    order?.isTaxExempt === true ||
    String(order?.taxClassification || '').toLowerCase() === 'exempt' ||
    String(order?.taxClassification || '').toLowerCase() === 'nil';

  if (sellerType === 'farmer') {
    return 'FARMER SALE RECEIPT';
  }
  if (hasGstin && taxTotal > 0) {
    return 'GST TAX INVOICE';
  }
  if (hasGstin && isVerifiedExempt) {
    return 'BILL OF SUPPLY';
  }
  return 'COMMERCIAL RECEIPT';
}

export function isCodPaymentMethod(method = '') {
  const m = normStatus(method);
  return m === 'cod' || m === 'cash on delivery' || m === 'cash';
}

function classifyAttemptStatus(rawStatus = '') {
  const s = normStatus(rawStatus);
  if (REJECTED_TOKENS.has(s) || s.includes('reject') || s.includes('fail')) return 'rejected';
  if (PENDING_VERIFICATION_TOKENS.has(s) || s.includes('pending verification') || s.includes('awaiting')) {
    return 'pending_verification';
  }
  if (VERIFIED_STATUS_TOKENS.has(s) || s === 'approved') return 'verified';
  return 'pending';
}

function normalizePaymentHistory(order) {
  const rawList =
    order?.paymentHistory ||
    order?.paymentAttempts ||
    order?.payments ||
    order?.paymentTransactions ||
    null;

  if (!Array.isArray(rawList) || rawList.length === 0) {
    return [];
  }

  const seen = new Set();
  const normalized = [];

  rawList.forEach((entry, index) => {
    if (!entry || typeof entry !== 'object') return;
    const rawId = entry.id ?? entry.paymentId ?? entry.attemptId ?? null;
    const rawUtr =
      entry.transactionReference ||
      entry.utrNumber ||
      entry.utr ||
      entry.referenceNumber ||
      '';
    const rawDate =
      entry.transactionDate ||
      entry.paymentDate ||
      entry.submittedAt ||
      entry.paidAt ||
      entry.verifiedAt ||
      entry.createdAt ||
      '';
    const rawAmount = toFiniteNumber(entry.amount ?? entry.amountPaid ?? entry.paidAmount);
    const dedupKey =
      rawId != null
        ? `id:${rawId}`
        : `ref:${rawUtr}|date:${rawDate}|amt:${rawAmount ?? ''}|idx:${rawUtr ? '' : index}`;
    if (seen.has(dedupKey)) return;
    seen.add(dedupKey);

    const methodRaw = entry.paymentMethod || entry.method || order?.paymentMethod || '';
    const isCod = isCodPaymentMethod(methodRaw);
    const rawStatus = entry.verificationStatus || entry.status || entry.paymentStatus || 'Pending';
    const bucket = classifyAttemptStatus(rawStatus);

    normalized.push({
      key: dedupKey,
      attemptNumber: Number(entry.attemptNumber) || index + 1,
      date: rawDate,
      submittedAt: entry.submittedAt || '',
      verifiedAt: entry.verifiedAt || '',
      rejectedAt: entry.rejectedAt || '',
      methodRaw,
      methodLabel: methodRaw ? formatPaymentMethodLabel(methodRaw) : '—',
      isCod,
      utrMasked: isCod ? '' : maskUtrNumber(rawUtr),
      hasUtr: Boolean(!isCod && String(rawUtr || '').trim()),
      statusLabel: formatPaymentStatusLabel(rawStatus) || rawStatus,
      bucket,
      rejectionReason: entry.rejectionReason || entry.failureReason || entry.remarks || '',
      amount: rawAmount != null ? roundMoney(rawAmount) : null,
      sortTime: rawDate ? dayjs(rawDate).valueOf() || 0 : 0,
    });
  });

  normalized.sort((a, b) => (a.sortTime - b.sortTime) || (a.attemptNumber - b.attemptNumber));
  return normalized;
}

/**
 * Fetches fresh Customer-authorized payment summary & attempts on demand for invoice generation.
 * Never fabricates zero balances if the payment API is unavailable.
 */
export async function enrichOrderWithPaymentsForInvoice(order) {
  if (!order || typeof order !== 'object') return order;
  const lookupKey = buildOrderPaymentLookupKey(order);
  if (!lookupKey) {
    return {
      ...order,
      paymentDataUnavailable: true,
      paymentDataError: 'Order identifier unavailable for payment lookup.',
    };
  }
  try {
    const summary = await fetchCustomerOrderPayments(lookupKey);
    const resolvedTotal =
      summary.orderTotal > 0 ? summary.orderTotal : toFiniteNumber(order.totalAmount) ?? 0;
    return {
      ...order,
      totalAmount: resolvedTotal,
      orderTotal: summary.orderTotal,
      amountPaid: summary.verifiedPaidAmount,
      verifiedPaidAmount: summary.verifiedPaidAmount,
      pendingVerificationAmount: summary.pendingVerificationAmount,
      remainingBalance: summary.remainingBalance,
      availableToPay: summary.availableToPay,
      canMakePayment: summary.canMakePayment,
      paymentRestrictionReason: summary.paymentRestrictionReason,
      paymentMethod: summary.paymentMethod || order.paymentMethod || '',
      paymentMode: summary.paymentMode || order.paymentMode || '',
      paymentStatus: summary.paymentStatus || order.paymentStatus || '',
      sellerName: summary.sellerName || order.sellerName || '',
      sellerType: summary.sellerType || order.sellerType || '',
      paymentHistory: Array.isArray(summary.attempts) ? summary.attempts : [],
      paymentDataUnavailable: false,
      paymentDataError: '',
    };
  } catch (err) {
    return {
      ...order,
      paymentDataUnavailable: true,
      paymentDataError:
        err?.message || 'Latest payment summary is currently unavailable from the server.',
    };
  }
}

/**
 * Runs an async worker over items with bounded concurrency (preserves output order).
 */
export async function enrichOrdersWithConcurrency(items = [], worker, concurrency = 3) {
  const list = Array.isArray(items) ? items : [];
  if (list.length === 0) return [];
  const results = new Array(list.length);
  let nextIdx = 0;
  const limit = Math.max(1, Math.min(concurrency, list.length));

  const runNext = async () => {
    while (nextIdx < list.length) {
      const current = nextIdx++;
      results[current] = await worker(list[current], current);
    }
  };

  await Promise.all(Array.from({ length: limit }, () => runNext()));
  return results;
}

/**
 * Returns authoritative financial & payment badge data strictly adhering to:
 * - Only verified payments count toward paidAmountVerified.
 * - Pending verification amounts are displayed separately, never added to Grand Total.
 * - Rejected payments never reduce remainingBalance.
 * - Never treats a submitted UTR as verified.
 * - Never fabricates missing data.
 */
export function buildInvoicePaymentModel(order) {
  const grandTotal = roundMoney(toFiniteNumber(order?.totalAmount) ?? 0);
  const deliveryCharges = toFiniteNumber(order?.deliveryCharges ?? order?.shippingCharges ?? order?.transportCharges);
  const discountAmount = toFiniteNumber(order?.discountAmount ?? order?.discount);
  const cgst = roundMoney(toFiniteNumber(order?.cgstAmount) ?? 0);
  const sgst = roundMoney(toFiniteNumber(order?.sgstAmount) ?? 0);
  const igst = roundMoney(toFiniteNumber(order?.igstAmount) ?? 0);
  const explicitTax = toFiniteNumber(order?.taxAmount);
  const totalTax = roundMoney(explicitTax != null ? explicitTax : cgst + sgst + igst);

  const explicitSubtotal = toFiniteNumber(order?.subtotalAmount ?? order?.subtotal);
  const subtotal = roundMoney(
    explicitSubtotal != null
      ? explicitSubtotal
      : Math.max(
          0,
          grandTotal - totalTax - Math.max(0, deliveryCharges ?? 0) + Math.max(0, discountAmount ?? 0)
        )
  );

  const rawMethod = order?.paymentMethod || order?.paymentTerms || '';
  const isCod = isCodPaymentMethod(rawMethod);
  const rawOrderPayStatus = String(order?.paymentStatus || '').trim();
  const normOrderPayStatus = normStatus(rawOrderPayStatus);

  const paymentDataUnavailable = Boolean(order?.paymentDataUnavailable);
  const paymentDataError = order?.paymentDataError || '';

  const history = normalizePaymentHistory(order);
  const hasHistory = history.length > 0;
  const apiPaid = toFiniteNumber(order?.verifiedPaidAmount ?? order?.amountPaid);
  const apiPending = toFiniteNumber(order?.pendingVerificationAmount);
  const apiRemaining = toFiniteNumber(order?.remainingBalance);
  const apiAvailable = toFiniteNumber(order?.availableToPay);

  let paidAmountVerified = 0;
  let pendingVerificationAmount = null;

  if (hasHistory) {
    paidAmountVerified = roundMoney(
      history
        .filter((h) => h.bucket === 'verified' && h.amount != null && h.amount > 0)
        .reduce((sum, h) => sum + h.amount, 0)
    );
    const pendingSum = roundMoney(
      history
        .filter((h) => h.bucket === 'pending_verification' && h.amount != null && h.amount > 0)
        .reduce((sum, h) => sum + h.amount, 0)
    );
    if (pendingSum > 0) pendingVerificationAmount = pendingSum;
  } else if (!paymentDataUnavailable || apiPaid != null) {
    const statusIsPendingVerify =
      PENDING_VERIFICATION_TOKENS.has(normOrderPayStatus) ||
      normOrderPayStatus.includes('pending verification');
    const statusIsRejected =
      REJECTED_TOKENS.has(normOrderPayStatus) || normOrderPayStatus.includes('reject');
    const statusIsPaid =
      normOrderPayStatus === 'paid' ||
      normOrderPayStatus === 'paid in full' ||
      normOrderPayStatus === 'settled' ||
      normOrderPayStatus === 'completed';

    if (apiPaid != null && apiPaid >= 0) {
      // Only treat backend verified paid / amountPaid as verified
      if (!statusIsPendingVerify && !statusIsRejected) {
        paidAmountVerified = roundMoney(apiPaid);
      } else if (statusIsPendingVerify && apiPaid > 0 && apiPaid < grandTotal) {
        // Backend may report previously verified partial amount while another attempt awaits verification
        paidAmountVerified = roundMoney(apiPaid);
      }
    } else if (statusIsPaid) {
      paidAmountVerified = grandTotal;
    }

    if (apiPending != null && apiPending > 0) {
      pendingVerificationAmount = roundMoney(apiPending);
    }
  }

  const hasPaidField =
    hasHistory ||
    apiPaid != null ||
    (!paymentDataUnavailable &&
      (normOrderPayStatus === 'paid' ||
        normOrderPayStatus === 'paid in full' ||
        normOrderPayStatus === 'settled' ||
        normOrderPayStatus === 'completed'));

  const hasRemainingField =
    apiRemaining != null ||
    hasHistory ||
    (!paymentDataUnavailable && hasPaidField);

  const remainingBalance =
    apiRemaining != null && apiRemaining >= 0
      ? roundMoney(apiRemaining)
      : hasRemainingField
        ? roundMoney(Math.max(0, grandTotal - paidAmountVerified))
        : null;

  const hasAvailableField =
    apiAvailable != null ||
    (!paymentDataUnavailable && (hasHistory || hasRemainingField));

  const availableToPay =
    apiAvailable != null && apiAvailable >= 0
      ? roundMoney(apiAvailable)
      : hasAvailableField && remainingBalance != null
        ? roundMoney(Math.max(0, remainingBalance - (pendingVerificationAmount ?? 0)))
        : null;

  const hasRejectedAttempt =
    history.some((h) => h.bucket === 'rejected') ||
    REJECTED_TOKENS.has(normOrderPayStatus) ||
    normOrderPayStatus.includes('reject') ||
    normOrderPayStatus.includes('fail');
  const hasPendingVerification =
    (pendingVerificationAmount != null && pendingVerificationAmount > 0) ||
    history.some((h) => h.bucket === 'pending_verification') ||
    PENDING_VERIFICATION_TOKENS.has(normOrderPayStatus) ||
    normOrderPayStatus.includes('pending verification');

  const isFullyPaid =
    !paymentDataUnavailable && remainingBalance != null
      ? (grandTotal > 0 && remainingBalance <= 0 && paidAmountVerified >= grandTotal) ||
        (!hasPendingVerification && !hasRejectedAttempt && normOrderPayStatus === 'paid' && remainingBalance <= 0)
      : Boolean(
          hasRemainingField &&
            remainingBalance != null &&
            grandTotal > 0 &&
            remainingBalance <= 0 &&
            paidAmountVerified >= grandTotal
        );
  const isPartiallyPaid =
    !isFullyPaid &&
    (paidAmountVerified > 0 || normOrderPayStatus === 'partial' || normOrderPayStatus === 'partially paid');

  // Build dynamic payment status badges (supports showing BOTH Partially Paid + Pending Verification)
  const badges = [];
  if (paymentDataUnavailable && !rawOrderPayStatus && !hasPaidField && !isCod) {
    badges.push({ label: 'PAYMENT UNAVAILABLE', variant: 'pending' });
  } else if (isCod) {
    badges.push({ label: 'CASH ON DELIVERY', variant: 'cod' });
    if (isFullyPaid) badges.push({ label: 'PAID IN FULL', variant: 'paid' });
    else if (isPartiallyPaid) badges.push({ label: 'PARTIALLY PAID', variant: 'partial' });
    else if (paymentDataUnavailable && !rawOrderPayStatus) badges.push({ label: 'STATUS UNAVAILABLE', variant: 'pending' });
    else badges.push({ label: 'PAYMENT PENDING', variant: 'pending' });
  } else {
    if (isFullyPaid) {
      badges.push({ label: 'PAID IN FULL', variant: 'paid' });
    } else if (isPartiallyPaid) {
      badges.push({ label: 'PARTIALLY PAID', variant: 'partial' });
      if (hasPendingVerification) {
        badges.push({ label: 'PENDING VERIFICATION', variant: 'pending_verification' });
      }
    } else if (hasPendingVerification) {
      badges.push({ label: 'PENDING VERIFICATION', variant: 'pending_verification' });
    } else if (hasRejectedAttempt) {
      badges.push({ label: 'REJECTED', variant: 'rejected' });
    } else if (paymentDataUnavailable && !rawOrderPayStatus) {
      badges.push({ label: 'PAYMENT UNAVAILABLE', variant: 'pending' });
    } else {
      badges.push({ label: 'PAYMENT PENDING', variant: 'pending' });
    }
    if (hasRejectedAttempt && !badges.some((b) => b.variant === 'rejected')) {
      badges.push({ label: 'REJECTED ATTEMPT', variant: 'rejected' });
    }
  }

  let paymentType = '—';
  if (isFullyPaid) {
    paymentType = history.filter((h) => h.bucket === 'verified').length > 1 ? 'Multiple / Full Payment' : 'Full Payment';
  } else if (isPartiallyPaid) {
    paymentType = 'Partial Payment';
  } else if (isCod) {
    paymentType = 'Pay on Delivery';
  } else if (order?.paymentMode) {
    paymentType = `${order.paymentMode} Payment`;
  }

  const latestAttempt = history.length > 0 ? history[history.length - 1] : null;
  const latestRawUtr =
    order?.latestUtrNumber ||
    order?.utrNumber ||
    order?.transactionReference ||
    '';
  const latestUtrMasked = isCod
    ? ''
    : latestAttempt?.utrMasked || maskUtrNumber(latestRawUtr);

  const paymentDate =
    latestAttempt?.date ||
    latestAttempt?.submittedAt ||
    order?.paymentDate ||
    order?.lastPaymentDate ||
    '';

  const verificationStatus = isCod
    ? isFullyPaid
      ? 'Collected'
      : 'Not Required (COD)'
    : latestAttempt?.statusLabel ||
      formatPaymentStatusLabel(rawOrderPayStatus) ||
      (paymentDataUnavailable ? 'Unavailable' : rawOrderPayStatus ? rawOrderPayStatus : 'Pending');

  return {
    grandTotal,
    subtotal,
    deliveryCharges: deliveryCharges != null && deliveryCharges > 0 ? roundMoney(deliveryCharges) : 0,
    discountAmount: discountAmount != null && discountAmount > 0 ? roundMoney(discountAmount) : 0,
    cgst,
    sgst,
    igst,
    totalTax,
    paidAmountVerified,
    hasPaidField,
    pendingVerificationAmount,
    remainingBalance,
    hasRemainingField,
    availableToPay,
    hasAvailableField,
    paymentDataUnavailable,
    paymentDataError,
    isCod,
    paymentMethodLabel: rawMethod ? formatPaymentMethodLabel(rawMethod) : 'Unavailable',
    paymentType,
    paymentDate,
    latestUtrMasked,
    verificationStatus,
    badges,
    history,
    hasHistory,
  };
}

export function buildSafeInvoiceFilename(orderCode) {
  const clean = String(orderCode || 'ORDER')
    .trim()
    .replace(/[^A-Za-z0-9_-]+/g, '_');
  return `ARPPB_Invoice_${clean}.pdf`;
}

export function buildBulkInvoiceZipFilename() {
  return `AgriConnect_Invoices_${dayjs().format('YYYYMMDD')}.zip`;
}
