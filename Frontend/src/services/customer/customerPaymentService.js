/**
 * Customer Multi-Vendor & Remaining Payment Service Boundary
 *
 * Active Customer-authorized Backend Contracts:
 * - GET  /api/v1/customer/cart/payment-options
 * - GET  /api/v1/customer/orders/{orderId}/payments
 * - GET  /api/v1/customer/orders/{orderId}/payment-details
 * - POST /api/v1/customer/orders/{orderId}/payment-reference
 *
 * Note: Gracefully handles 400/401/404/405/409/500/501 and network failures
 * without inventing or hardcoding sample seller payment details or balances.
 */

import api from '../../API/Config';
import { parseCustomerApiError } from './customerMarketplaceService';

export const CUSTOMER_PAYMENT_METHODS = {
  UPI: 'UPI',
  BANK_TRANSFER: 'BankTransfer',
  COD: 'COD',
};

export const PAYMENT_METHOD_LABELS = {
  UPI: 'UPI',
  BankTransfer: 'Bank Transfer',
  COD: 'Cash on Delivery',
};

export const PAYMENT_STATUS_LABELS = {
  Unpaid: 'Unpaid',
  PendingVerification: 'Pending Verification',
  'Pending Verification': 'Pending Verification',
  Paid: 'Paid',
  'Paid in Full': 'Paid in Full',
  Failed: 'Failed',
  Rejected: 'Rejected',
  Partial: 'Partially Paid',
  'Partially Paid': 'Partially Paid',
  Cancelled: 'Cancelled',
};

const CUSTOMER_CART_PAYMENT_OPTIONS_PATH = '/api/v1/customer/cart/payment-options';
const CUSTOMER_ORDER_PAYMENTS_PATH = (orderId) =>
  `/api/v1/customer/orders/${encodeURIComponent(orderId)}/payments`;
const CUSTOMER_ORDER_PAYMENT_DETAILS_PATH = (orderId) =>
  `/api/v1/customer/orders/${encodeURIComponent(orderId)}/payment-details`;
const CUSTOMER_ORDER_PAYMENT_REF_PATH = (orderId) =>
  `/api/v1/customer/orders/${encodeURIComponent(orderId)}/payment-reference`;

/**
 * Always masks bank account numbers except for the last 4 digits.
 */
export function maskBankAccountNumber(accountNumber = '') {
  const clean = String(accountNumber || '').trim();
  if (!clean) return '';
  if (clean.startsWith('XXXX') || clean.startsWith('xxxx')) return clean.toUpperCase();
  if (clean.length <= 4) return clean;
  return `${'X'.repeat(Math.max(4, clean.length - 4))}${clean.slice(-4)}`;
}

export function normalizePaymentMethodKey(rawMethod = '') {
  const clean = String(rawMethod || '').trim();
  if (!clean) return '';
  const low = clean.toLowerCase();
  if (low === 'cod' || low.includes('cash on delivery') || low === 'cash') {
    return CUSTOMER_PAYMENT_METHODS.COD;
  }
  if (
    low === 'banktransfer' ||
    low === 'bank transfer' ||
    low === 'bank_transfer' ||
    low === 'neft' ||
    low === 'rtgs' ||
    low === 'imps'
  ) {
    return CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER;
  }
  if (low === 'upi') {
    return CUSTOMER_PAYMENT_METHODS.UPI;
  }
  return '';
}

export function formatPaymentMethodLabel(method) {
  if (!method) return '';
  const norm = normalizePaymentMethodKey(method);
  return PAYMENT_METHOD_LABELS[norm || method] || String(method);
}

export function formatPaymentStatusLabel(status) {
  if (!status) return '';
  const clean = String(status).trim();
  if (clean === 'PendingVerification') return 'Pending Verification';
  return PAYMENT_STATUS_LABELS[clean] || clean;
}

export function isValidUtrReference(value = '') {
  const clean = String(value || '').trim();
  return /^[A-Za-z0-9\-_/]{6,40}$/.test(clean);
}

/**
 * Validates a transaction reference using backend PaymentCalculationHelper rules:
 * - UPI: 6-40 chars, letters/digits/-/_ only (no '/'), at least 6 alphanumeric chars
 * - BankTransfer: 6-40 chars, letters/digits/-/_// allowed, at least 6 alphanumeric chars
 */
export function validateUtrForMethod(value = '', method = '') {
  const clean = String(value || '').trim();
  const normalizedMethod = normalizePaymentMethodKey(method);
  if (!clean) {
    return {
      isValid: false,
      error: 'Enter the UTR / transaction reference number for this transfer.',
    };
  }
  if (clean.length < 6 || clean.length > 40) {
    return {
      isValid: false,
      error: 'Enter a valid 6 to 40 character alphanumeric UTR / transaction reference.',
    };
  }
  const alphaNumCount = (clean.match(/[A-Za-z0-9]/g) || []).length;
  const formatOk =
    normalizedMethod === CUSTOMER_PAYMENT_METHODS.UPI
      ? /^[A-Za-z0-9\-_]{6,40}$/.test(clean)
      : /^[A-Za-z0-9\-_/]{6,40}$/.test(clean);

  if (!formatOk || alphaNumCount < 6) {
    return {
      isValid: false,
      error:
        normalizedMethod === CUSTOMER_PAYMENT_METHODS.UPI
          ? 'Enter a valid UPI UTR reference (6–40 chars, at least 6 letters/digits; -, _ allowed).'
          : 'Enter a valid bank reference (6–40 chars, at least 6 letters/digits; -, _, / allowed).',
    };
  }
  return { isValid: true, error: '' };
}

/**
 * Resolves the canonical order identifier for Customer payment APIs.
 * Prefers formatted backend order codes (ORD-, FS-, ORD-MM-, MM-, SALE-)
 * so multi-seller numeric DB IDs never collide, and never strips digits from codes.
 */
export function buildOrderPaymentLookupKey(order) {
  if (!order) return '';
  if (typeof order === 'string' || typeof order === 'number') {
    return String(order).trim();
  }
  const candidates = [order.orderId, order.saleCode, order.id, order.displayOrderId, order.rawId];
  for (const cand of candidates) {
    const clean = String(cand ?? '').trim();
    if (clean) return clean;
  }
  return '';
}

export function generateClientRequestId() {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  const rand = Math.random().toString(36).slice(2, 10);
  return `PAY-${Date.now()}-${rand}`.slice(0, 64);
}

export function isHttpOrDataImageUrl(value = '') {
  const clean = String(value || '').trim();
  if (!clean) return false;
  return (
    clean.startsWith('data:image/') ||
    clean.startsWith('https://') ||
    clean.startsWith('http://') ||
    clean.startsWith('/')
  );
}

export function isUpiUri(value = '') {
  return String(value || '').trim().toLowerCase().startsWith('upi://');
}

function toFiniteMoney(val) {
  if (val === null || val === undefined || val === '') return null;
  const n = Number(val);
  return Number.isFinite(n) ? n : null;
}

export function parsePaymentApiError(err, fallback = 'Unable to complete payment request.') {
  const status = err?.response?.status ?? err?.status ?? null;
  const responseBody = err?.response?.data;
  const serverMessage =
    (typeof responseBody?.message === 'string' && responseBody.message.trim()) ||
    (typeof responseBody?.Message === 'string' && responseBody.Message.trim()) ||
    (typeof responseBody?.title === 'string' && responseBody.title.trim()) ||
    '';

  const isNetworkError =
    !err?.response &&
    (err?.code === 'ERR_NETWORK' ||
      err?.code === 'ECONNABORTED' ||
      /network error|timeout|failed to fetch/i.test(String(err?.message || '')));

  const hintsMissingProcedure = /procedure .* does not exist|stored procedure|1305/i.test(
    serverMessage || String(err?.message || '')
  );
  const isUnavailable = status === 404 || status === 405 || status === 501 || hintsMissingProcedure;
  const isUncertain = Boolean(isNetworkError || (status != null && status >= 500));

  let message = serverMessage;
  if (!message) {
    if (status === 401) {
      message = 'Your session has expired. Please sign in as a Customer and try again.';
    } else if (status === 400) {
      message = 'Invalid payment amount or transaction reference. Please review and try again.';
    } else if (status === 409) {
      message =
        'Payment conflict detected (duplicate UTR, already paid, or order updated). Please refresh payment status.';
    } else if (status === 404) {
      message = 'Payment information for this order is currently unavailable.';
    } else if (status === 405 || status === 501) {
      message = 'This payment feature is not yet available on the backend server.';
    } else if (status != null && status >= 500) {
      message = hintsMissingProcedure
        ? 'Backend payment database setup is incomplete. Please contact support.'
        : 'Server error while processing the payment request. Please refresh payment status before retrying.';
    } else if (isNetworkError) {
      message =
        'Network error — unable to confirm whether the request reached the server. Please refresh payment status before retrying.';
    } else {
      const parsed = parseCustomerApiError(err, fallback);
      message = parsed?.message || fallback;
    }
  }

  const error = new Error(message);
  error.status = status;
  error.isNetworkError = isNetworkError;
  error.isUnavailable = isUnavailable;
  error.isUncertain = isUncertain;
  return error;
}

function normalizePaymentAttempt(raw = {}, fallbackIndex = 0) {
  if (!raw || typeof raw !== 'object') return null;
  const amount = toFiniteMoney(raw.amount ?? raw.Amount);
  const methodRaw = raw.paymentMethod || raw.PaymentMethod || '';
  return {
    attemptId: raw.attemptId ?? raw.AttemptId ?? raw.id ?? null,
    attemptNumber: Number(raw.attemptNumber ?? raw.AttemptNumber ?? fallbackIndex + 1) || fallbackIndex + 1,
    amount: amount != null ? amount : 0,
    paymentMethod: normalizePaymentMethodKey(methodRaw) || String(methodRaw || '').trim(),
    transactionReference: raw.transactionReference ?? raw.TransactionReference ?? '',
    transactionDate: raw.transactionDate ?? raw.TransactionDate ?? null,
    submittedAt: raw.submittedAt ?? raw.SubmittedAt ?? raw.createdAt ?? null,
    verificationStatus: raw.verificationStatus ?? raw.VerificationStatus ?? raw.status ?? 'Pending Verification',
    verifiedAt: raw.verifiedAt ?? raw.VerifiedAt ?? null,
    rejectedAt: raw.rejectedAt ?? raw.RejectedAt ?? null,
    rejectionReason: raw.rejectionReason ?? raw.RejectionReason ?? '',
    attemptSource: raw.attemptSource ?? raw.AttemptSource ?? '',
  };
}

function normalizeOrderPaymentsSummary(raw = {}) {
  const attemptsRaw = Array.isArray(raw.attempts)
    ? raw.attempts
    : Array.isArray(raw.Attempts)
      ? raw.Attempts
      : [];
  const attempts = attemptsRaw
    .map((entry, idx) => normalizePaymentAttempt(entry, idx))
    .filter(Boolean);

  return {
    orderId: raw.orderId ?? raw.OrderId ?? null,
    orderCode: raw.orderCode ?? raw.OrderCode ?? '',
    sellerId: raw.sellerId ?? raw.SellerId ?? null,
    sellerType: raw.sellerType ?? raw.SellerType ?? '',
    sellerName: raw.sellerName ?? raw.SellerName ?? '',
    orderTotal: toFiniteMoney(raw.orderTotal ?? raw.OrderTotal) ?? 0,
    verifiedPaidAmount: toFiniteMoney(raw.verifiedPaidAmount ?? raw.VerifiedPaidAmount) ?? 0,
    pendingVerificationAmount:
      toFiniteMoney(raw.pendingVerificationAmount ?? raw.PendingVerificationAmount) ?? 0,
    remainingBalance: toFiniteMoney(raw.remainingBalance ?? raw.RemainingBalance) ?? 0,
    availableToPay: toFiniteMoney(raw.availableToPay ?? raw.AvailableToPay) ?? 0,
    paymentMethod: raw.paymentMethod ?? raw.PaymentMethod ?? '',
    paymentMode: raw.paymentMode ?? raw.PaymentMode ?? 'Full',
    paymentStatus: raw.paymentStatus ?? raw.PaymentStatus ?? 'Unpaid',
    canMakePayment: Boolean(raw.canMakePayment ?? raw.CanMakePayment),
    paymentRestrictionReason: raw.paymentRestrictionReason ?? raw.PaymentRestrictionReason ?? null,
    attempts,
  };
}

function normalizeOrderPaymentDetails(raw = {}) {
  const rawBank = raw.bankDetails || raw.BankDetails || null;
  const fullAcc = String(
    rawBank?.fullAccountNumber ||
      rawBank?.FullAccountNumber ||
      rawBank?.accountNumber ||
      raw.fullAccountNumber ||
      ''
  ).trim();
  const ifsc = String(rawBank?.ifscCode || rawBank?.IfscCode || raw.ifscCode || '').trim();
  const hasBank = Boolean(fullAcc && ifsc);

  const upiId = raw.upiId || raw.UpiId ? String(raw.upiId || raw.UpiId).trim() : '';
  const upiQrData = raw.upiQrData || raw.UpiQrData ? String(raw.upiQrData || raw.UpiQrData).trim() : '';
  const upiQrImageBase64 =
    raw.upiQrImageBase64 || raw.UpiQrImageBase64
      ? String(raw.upiQrImageBase64 || raw.UpiQrImageBase64).trim()
      : '';

  return {
    orderId: raw.orderId ?? raw.OrderId ?? '',
    displayOrderId: raw.displayOrderId ?? raw.DisplayOrderId ?? null,
    vendorId: raw.vendorId ?? raw.VendorId ?? 0,
    sellerId: raw.sellerId ?? raw.SellerId ?? raw.vendorId ?? 0,
    sellerType: raw.sellerType ?? raw.SellerType ?? 'Vendor',
    sellerName: raw.sellerName ?? raw.SellerName ?? '',
    upiId,
    upiQrData,
    upiQrImageBase64,
    qrAmount: toFiniteMoney(raw.qrAmount ?? raw.QrAmount),
    isUpiAvailable:
      typeof (raw.isUpiAvailable ?? raw.IsUpiAvailable) === 'boolean'
        ? Boolean(raw.isUpiAvailable ?? raw.IsUpiAvailable)
        : Boolean(upiId || upiQrData || upiQrImageBase64),
    isBankTransferAvailable:
      typeof (raw.isBankTransferAvailable ?? raw.IsBankTransferAvailable) === 'boolean'
        ? Boolean(raw.isBankTransferAvailable ?? raw.IsBankTransferAvailable)
        : hasBank,
    amountPayable: toFiniteMoney(raw.amountPayable ?? raw.AmountPayable),
    orderTotal: toFiniteMoney(raw.orderTotal ?? raw.OrderTotal),
    verifiedPaidAmount: toFiniteMoney(raw.verifiedPaidAmount ?? raw.VerifiedPaidAmount),
    pendingVerificationAmount: toFiniteMoney(
      raw.pendingVerificationAmount ?? raw.PendingVerificationAmount
    ),
    remainingBalance: toFiniteMoney(raw.remainingBalance ?? raw.RemainingBalance),
    availableToPay: toFiniteMoney(raw.availableToPay ?? raw.AvailableToPay),
    paymentMethod: raw.paymentMethod ?? raw.PaymentMethod ?? '',
    paymentMode: raw.paymentMode ?? raw.PaymentMode ?? 'Full',
    paymentStatus: raw.paymentStatus ?? raw.PaymentStatus ?? 'Unpaid',
    canMakePayment:
      typeof (raw.canMakePayment ?? raw.CanMakePayment) === 'boolean'
        ? Boolean(raw.canMakePayment ?? raw.CanMakePayment)
        : null,
    paymentRestrictionReason: raw.paymentRestrictionReason ?? raw.PaymentRestrictionReason ?? null,
    bankDetails: hasBank
      ? {
          accountHolderName: rawBank?.accountHolderName || rawBank?.AccountHolderName || '',
          bankName: rawBank?.bankName || rawBank?.BankName || '',
          branchName: rawBank?.branchName || rawBank?.BranchName || '',
          fullAccountNumber: fullAcc,
          accountNumber: fullAcc,
          maskedAccountNumber: maskBankAccountNumber(fullAcc),
          ifscCode: ifsc,
        }
      : null,
  };
}

/**
 * Checks whether a seller payment-option object includes usable UPI details.
 */
export function hasVendorUpiDetails(vendorOption) {
  if (!vendorOption || typeof vendorOption !== 'object') return false;
  const upiId = String(vendorOption.upiId || '').trim();
  const upiQrData = String(vendorOption.upiQrData || '').trim();
  const upiQrImageBase64 = String(vendorOption.upiQrImageBase64 || '').trim();
  return Boolean(upiId || upiQrData || upiQrImageBase64);
}

/**
 * Checks whether a seller payment-option object includes complete bank transfer details.
 */
export function hasVendorBankDetails(vendorOption) {
  if (!vendorOption || typeof vendorOption !== 'object') return false;
  const bank = vendorOption.bankDetails;
  const accountNumber = String(
    bank?.fullAccountNumber || bank?.accountNumber || vendorOption.fullAccountNumber || vendorOption.accountNumber || ''
  ).trim();
  const ifscCode = String(bank?.ifscCode || vendorOption.ifscCode || '').trim();
  return Boolean(accountNumber && ifscCode);
}

function normalizeSellerPaymentMap(rawList = [], idKey = 'vendorId') {
  const map = {};
  (Array.isArray(rawList) ? rawList : []).forEach((entry) => {
    if (!entry || typeof entry !== 'object') return;
    const rawId =
      entry[idKey] ??
      entry.farmerId ??
      entry.FarmerId ??
      entry.sellerId ??
      entry.SellerId ??
      entry.vendorId ??
      entry.VendorId ??
      entry.middlemanId ??
      entry.MiddlemanId ??
      entry.id ??
      entry.Id;
    if (rawId === undefined || rawId === null) return;

    const rawBank =
      entry.bankDetails && typeof entry.bankDetails === 'object'
        ? entry.bankDetails
        : entry.BankDetails && typeof entry.BankDetails === 'object'
          ? entry.BankDetails
          : null;
    const fullAcc = String(
      rawBank?.fullAccountNumber ||
        rawBank?.FullAccountNumber ||
        entry.fullAccountNumber ||
        entry.FullAccountNumber ||
        rawBank?.accountNumber ||
        rawBank?.AccountNumber ||
        entry.accountNumber ||
        entry.AccountNumber ||
        ''
    ).trim();
    const ifsc = String(
      rawBank?.ifscCode || rawBank?.IfscCode || entry.ifscCode || entry.IfscCode || ''
    ).trim();
    const hasBank = Boolean(fullAcc && ifsc);
    const upiId = entry.upiId || entry.UpiId ? String(entry.upiId || entry.UpiId).trim() : '';
    const upiQrData = String(
      entry.upiQrData || entry.UpiQrData || entry.upiQrUrl || entry.UpiQrUrl || ''
    ).trim();
    const upiQrImageBase64 = String(
      entry.upiQrImageBase64 || entry.UpiQrImageBase64 || ''
    ).trim();
    const hasUpi = Boolean(upiId || upiQrData || upiQrImageBase64);

    map[String(rawId)] = {
      ...entry,
      [idKey]: Number(rawId),
      sellerName: entry.sellerName || entry.SellerName || entry.vendorBusinessName || '',
      upiId,
      upiQrData,
      upiQrImageBase64,
      isUpiAvailable:
        typeof (entry.isUpiAvailable ?? entry.IsUpiAvailable) === 'boolean'
          ? Boolean(entry.isUpiAvailable ?? entry.IsUpiAvailable)
          : hasUpi,
      isBankTransferAvailable:
        typeof (entry.isBankTransferAvailable ?? entry.IsBankTransferAvailable) === 'boolean'
          ? Boolean(entry.isBankTransferAvailable ?? entry.IsBankTransferAvailable)
          : hasBank,
      bankDetails: hasBank
        ? {
            accountHolderName:
              rawBank?.accountHolderName ||
              rawBank?.AccountHolderName ||
              entry.accountHolderName ||
              entry.AccountHolderName ||
              '',
            bankName: rawBank?.bankName || rawBank?.BankName || entry.bankName || entry.BankName || '',
            branchName:
              rawBank?.branchName || rawBank?.BranchName || entry.branchName || entry.BranchName || '',
            fullAccountNumber: fullAcc,
            accountNumber: rawBank?.maskedAccountNumber || fullAcc,
            maskedAccountNumber: rawBank?.maskedAccountNumber || maskBankAccountNumber(fullAcc),
            ifscCode: ifsc,
          }
        : null,
    };
  });
  return map;
}

/**
 * Fetches masked seller payment instructions (UPI ID / QR / bank account)
 * for sellers currently in the customer's cart.
 * Returns { available: false, vendors: {}, farmers: {}, middlemen: {}, errorMessage } gracefully if the backend
 * endpoint is not yet deployed (404 / 405 / 501).
 */
export async function fetchCustomerCartPaymentOptions(vendorIds = [], farmerIds = [], middlemanIds = []) {
  const toUniqueIds = (ids) =>
    Array.from(
      new Set(
        (ids || [])
          .map((id) => Number(id))
          .filter((id) => Number.isFinite(id) && id > 0)
      )
    );

  const uniqueIds = toUniqueIds(vendorIds);
  const uniqueFarmerIds = toUniqueIds(farmerIds);
  const uniqueMiddlemanIds = toUniqueIds(middlemanIds);

  if (uniqueIds.length === 0 && uniqueFarmerIds.length === 0 && uniqueMiddlemanIds.length === 0) {
    return { available: true, vendors: {}, farmers: {}, middlemen: {}, errorMessage: '' };
  }

  try {
    const params = {};
    if (uniqueIds.length > 0) params.vendorIds = uniqueIds.join(',');
    if (uniqueFarmerIds.length > 0) params.farmerIds = uniqueFarmerIds.join(',');
    if (uniqueMiddlemanIds.length > 0) params.middlemanIds = uniqueMiddlemanIds.join(',');
    const response = await api.get(CUSTOMER_CART_PAYMENT_OPTIONS_PATH, { params });
    const body = response.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to load seller payment options.');
    }

    const payloadData = body?.data || body?.Data || {};
    const rawList = Array.isArray(payloadData?.vendors)
      ? payloadData.vendors
      : Array.isArray(payloadData?.Vendors)
        ? payloadData.Vendors
        : Array.isArray(body?.data)
          ? body.data
          : [];
    const rawFarmers = Array.isArray(payloadData?.farmers)
      ? payloadData.farmers
      : Array.isArray(payloadData?.Farmers)
        ? payloadData.Farmers
        : [];
    const rawMiddlemen = Array.isArray(payloadData?.middlemen)
      ? payloadData.middlemen
      : Array.isArray(payloadData?.Middlemen)
        ? payloadData.Middlemen
        : [];
    const vendors = normalizeSellerPaymentMap(rawList, 'vendorId');
    const farmers = normalizeSellerPaymentMap(rawFarmers, 'farmerId');
    const middlemen = normalizeSellerPaymentMap(rawMiddlemen, 'middlemanId');
    return { available: true, vendors, farmers, middlemen, errorMessage: '' };
  } catch (err) {
    const status = err?.response?.status || err?.status;
    if (status === 404 || status === 405 || status === 501) {
      return {
        available: false,
        vendors: {},
        farmers: {},
        middlemen: {},
        errorMessage:
          'Seller UPI and bank transfer details are currently unavailable. You can continue with Cash on Delivery.',
      };
    }

    const parsed = parseCustomerApiError(err, 'Unable to load seller payment options.');
    return {
      available: false,
      vendors: {},
      farmers: {},
      middlemen: {},
      errorMessage:
        parsed.message ||
        'Seller UPI and bank transfer details are currently unavailable. You can continue with Cash on Delivery.',
    };
  }
}

/**
 * Fetches authoritative payment summary & attempt history for a Customer-owned order.
 * Supports Vendor, Farmer, Middleman, and legacy Middleman order codes.
 */
export async function fetchCustomerOrderPayments(orderId) {
  const key = buildOrderPaymentLookupKey(orderId);
  if (!key) {
    throw parsePaymentApiError(new Error('Missing order identifier.'), 'Order identifier is required.');
  }
  try {
    const response = await api.get(CUSTOMER_ORDER_PAYMENTS_PATH(key));
    const body = response.data;
    if (body && body.success === false) {
      const err = new Error(body.message || 'Failed to load order payment summary.');
      err.status = response.status;
      throw err;
    }
    if (!body?.data || typeof body.data !== 'object') {
      const err = new Error('Order payment summary is unavailable.');
      err.status = 404;
      err.isUnavailable = true;
      throw err;
    }
    return normalizeOrderPaymentsSummary(body.data);
  } catch (err) {
    throw parsePaymentApiError(err, 'Unable to load order payment summary.');
  }
}

/**
 * Fetches seller UPI / bank payment details strictly for an order owned by the authenticated Customer.
 * Keeps full account number in memory only (never stored in browser storage).
 */
export async function fetchCustomerOrderPaymentDetails(orderId) {
  const key = buildOrderPaymentLookupKey(orderId);
  if (!key) return null;
  try {
    const response = await api.get(CUSTOMER_ORDER_PAYMENT_DETAILS_PATH(key));
    const body = response.data;
    if (body && body.success === false) {
      const err = new Error(body.message || 'Failed to load order payment details.');
      err.status = response.status;
      throw err;
    }
    return body?.data ? normalizeOrderPaymentDetails(body.data) : null;
  } catch (err) {
    const parsed = parsePaymentApiError(err, 'Unable to load order payment details.');
    if (parsed.status === 404 || parsed.status === 405 || parsed.status === 501) {
      return null;
    }
    throw parsed;
  }
}

/**
 * Submits a payment reference / UTR for an existing UPI or Bank Transfer order
 * (initial, additional partial, full remaining, or resubmission after rejection).
 * Never auto-retries uncertain submissions.
 */
export async function submitCustomerOrderPaymentReferenceApi(
  orderId,
  { paymentMethod, amount, transactionReference, transactionDate, clientRequestId } = {}
) {
  const key = buildOrderPaymentLookupKey(orderId);
  if (!key) {
    const err = new Error('Missing order identifier.');
    err.status = 400;
    throw err;
  }

  const normalizedMethod = paymentMethod ? normalizePaymentMethodKey(paymentMethod) : '';
  if (normalizedMethod === CUSTOMER_PAYMENT_METHODS.COD) {
    const err = new Error('Cash on Delivery orders do not accept online UTR payment references.');
    err.status = 400;
    throw err;
  }

  const cleanRef = String(transactionReference || '').trim();
  const utrCheck = validateUtrForMethod(cleanRef, normalizedMethod);
  if (!utrCheck.isValid) {
    const err = new Error(utrCheck.error);
    err.status = 400;
    throw err;
  }

  let normalizedAmount = null;
  if (amount !== undefined && amount !== null && amount !== '') {
    const numeric = Number(amount);
    if (!Number.isFinite(numeric) || numeric <= 0) {
      const err = new Error('Enter a payment amount greater than zero.');
      err.status = 400;
      throw err;
    }
    if (Math.abs(Math.round(numeric * 100) - numeric * 100) > 1e-6) {
      const err = new Error('Payment amount may have at most 2 decimal places.');
      err.status = 400;
      throw err;
    }
    normalizedAmount = Math.round(numeric * 100) / 100;
  }

  const cleanClientRequestId = String(clientRequestId || '').trim().slice(0, 64);

  try {
    const payload = {
      ...(normalizedMethod ? { paymentMethod: normalizedMethod } : {}),
      ...(normalizedAmount != null ? { amount: normalizedAmount } : {}),
      transactionReference: cleanRef,
      ...(transactionDate ? { transactionDate } : {}),
      ...(cleanClientRequestId ? { clientRequestId: cleanClientRequestId } : {}),
    };
    const response = await api.post(CUSTOMER_ORDER_PAYMENT_REF_PATH(key), payload);
    const body = response.data;
    if (body && body.success === false) {
      const err = new Error(body.message || 'Failed to submit payment reference.');
      err.status = response.status;
      throw err;
    }
    return body?.data || null;
  } catch (err) {
    throw parsePaymentApiError(err, 'Failed to submit payment reference.');
  }
}

/**
 * Validates per-vendor payment selections before checkout submission.
 * Returns { isValid, errors } keyed by vendor groupKey.
 */
export function validateVendorPaymentSelections(
  vendorGroups = [],
  selections = {},
  paymentOptionsByVendor = null
) {
  const errors = {};
  let isValid = true;
  const optionsMap =
    paymentOptionsByVendor && typeof paymentOptionsByVendor === 'object'
      ? paymentOptionsByVendor
      : null;

  vendorGroups.forEach((group) => {
    const sel = selections[group.groupKey] || {};
    const method = sel.paymentMethod;
    const groupErr = {};
    const vendorOption =
      optionsMap && group.vendorId != null ? optionsMap[String(group.vendorId)] || null : null;

    if (
      method !== CUSTOMER_PAYMENT_METHODS.UPI &&
      method !== CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER &&
      method !== CUSTOMER_PAYMENT_METHODS.COD
    ) {
      groupErr.paymentMethod = `Select a payment method for ${group.sellerName}.`;
      isValid = false;
    } else if (method === CUSTOMER_PAYMENT_METHODS.UPI) {
      if (optionsMap && !hasVendorUpiDetails(vendorOption)) {
        groupErr.paymentMethod = `UPI details are unavailable for ${group.sellerName}. Please select Cash on Delivery.`;
        isValid = false;
      } else {
        const ref = String(sel.transactionReference || '').trim();
        if (!ref) {
          groupErr.transactionReference =
            'Enter the UTR / transaction reference number for this transfer.';
          isValid = false;
        } else if (!isValidUtrReference(ref)) {
          groupErr.transactionReference =
            'UTR / reference must be 6–40 characters (letters, numbers, -, _, /).';
          isValid = false;
        }
      }
    } else if (method === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER) {
      if (optionsMap && !hasVendorBankDetails(vendorOption)) {
        groupErr.paymentMethod = `Bank transfer details are unavailable for ${group.sellerName}. Please select Cash on Delivery.`;
        isValid = false;
      } else {
        const ref = String(sel.transactionReference || '').trim();
        if (!ref) {
          groupErr.transactionReference =
            'Enter the UTR / transaction reference number for this transfer.';
          isValid = false;
        } else if (!isValidUtrReference(ref)) {
          groupErr.transactionReference =
            'UTR / reference must be 6–40 characters (letters, numbers, -, _, /).';
          isValid = false;
        }
      }
    }

    if (Object.keys(groupErr).length > 0) {
      errors[group.groupKey] = groupErr;
    }
  });

  return { isValid, errors };
}

/**
 * Builds the normalized per-vendor payment array for checkout payload.
 */
export function buildVendorPaymentsPayload(
  vendorGroups = [],
  selections = {},
  paymentOptionsByVendor = null
) {
  const optionsMap =
    paymentOptionsByVendor && typeof paymentOptionsByVendor === 'object'
      ? paymentOptionsByVendor
      : null;

  return vendorGroups.map((group) => {
    const sel = selections[group.groupKey] || {};
    const vendorOption =
      optionsMap && group.vendorId != null ? optionsMap[String(group.vendorId)] || null : null;
    let method = sel.paymentMethod || CUSTOMER_PAYMENT_METHODS.COD;

    if (
      optionsMap &&
      ((method === CUSTOMER_PAYMENT_METHODS.UPI && !hasVendorUpiDetails(vendorOption)) ||
        (method === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER && !hasVendorBankDetails(vendorOption)))
    ) {
      method = CUSTOMER_PAYMENT_METHODS.COD;
    }

    const ref =
      method === CUSTOMER_PAYMENT_METHODS.UPI ||
      method === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER
        ? String(sel.transactionReference || '').trim()
        : null;

    return {
      groupKey: group.groupKey,
      vendorId: group.vendorId ? Number(group.vendorId) : null,
      sellerName: group.sellerName,
      amount: Number(group.subtotal) || 0,
      paymentMethod: method,
      ...(ref ? { transactionReference: ref } : {}),
    };
  });
}

