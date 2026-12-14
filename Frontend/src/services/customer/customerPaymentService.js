/**
 * Customer Multi-Vendor Payment Service Boundary
 *
 * Planned Backend Contract (not yet active until Backend payment endpoints are deployed):
 * - GET  /api/v1/customer/cart/payment-options
 * - POST /api/v1/customer/orders/{orderId}/payment-reference
 *
 * Note: Gracefully handles 404/405/501 when backend payment endpoints are not yet available,
 * without inventing or hardcoding sample vendor payment details.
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
  Paid: 'Paid',
  Failed: 'Failed',
  Partial: 'Partial',
};

const CUSTOMER_CART_PAYMENT_OPTIONS_PATH = '/api/v1/customer/cart/payment-options';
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

export function formatPaymentMethodLabel(method) {
  if (!method) return '';
  return PAYMENT_METHOD_LABELS[method] || String(method);
}

export function formatPaymentStatusLabel(status) {
  if (!status) return '';
  if (status === 'PendingVerification') return 'Pending Verification';
  return PAYMENT_STATUS_LABELS[status] || String(status);
}

export function isValidUtrReference(value = '') {
  const clean = String(value || '').trim();
  return /^[A-Za-z0-9\-_/]{6,40}$/.test(clean);
}

/**
 * Checks whether a vendor payment-option object includes usable UPI details.
 */
export function hasVendorUpiDetails(vendorOption) {
  if (!vendorOption || typeof vendorOption !== 'object') return false;
  const upiId = String(vendorOption.upiId || '').trim();
  const upiQrData = String(vendorOption.upiQrData || '').trim();
  return Boolean(upiId || upiQrData);
}

/**
 * Checks whether a vendor payment-option object includes complete bank transfer details.
 */
export function hasVendorBankDetails(vendorOption) {
  if (!vendorOption || typeof vendorOption !== 'object') return false;
  const bank = vendorOption.bankDetails;
  if (!bank || typeof bank !== 'object') return false;
  const accountNumber = String(bank.fullAccountNumber || bank.accountNumber || '').trim();
  const ifscCode = String(bank.ifscCode || '').trim();
  return Boolean(accountNumber && ifscCode);
}

function normalizeSellerPaymentMap(rawList = [], idKey = 'vendorId') {
  const map = {};
  (Array.isArray(rawList) ? rawList : []).forEach((entry) => {
    if (!entry || typeof entry !== 'object') return;
    const rawId = entry[idKey] ?? entry.vendorId ?? entry.farmerId ?? entry.middlemanId ?? entry.id;
    if (rawId === undefined || rawId === null) return;

    const rawBank = entry.bankDetails && typeof entry.bankDetails === 'object' ? entry.bankDetails : null;
    const fullAcc = String(
      rawBank?.fullAccountNumber ||
        entry.fullAccountNumber ||
        rawBank?.accountNumber ||
        entry.accountNumber ||
        ''
    ).trim();
    const ifsc = String(rawBank?.ifscCode || entry.ifscCode || '').trim();
    const hasBank = Boolean(fullAcc && ifsc);

    map[String(rawId)] = {
      ...entry,
      [idKey]: Number(rawId),
      sellerName: entry.sellerName || entry.vendorBusinessName || '',
      upiId: entry.upiId ? String(entry.upiId).trim() : '',
      upiQrData: entry.upiQrData || entry.upiQrUrl || '',
      bankDetails: hasBank
        ? {
            accountHolderName: rawBank?.accountHolderName || entry.accountHolderName || '',
            bankName: rawBank?.bankName || entry.bankName || '',
            branchName: rawBank?.branchName || entry.branchName || '',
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

    const rawList = Array.isArray(body?.data?.vendors)
      ? body.data.vendors
      : Array.isArray(body?.data)
        ? body.data
        : [];
    const vendors = normalizeSellerPaymentMap(rawList, 'vendorId');
    const farmers = normalizeSellerPaymentMap(body?.data?.farmers, 'farmerId');
    const middlemen = normalizeSellerPaymentMap(body?.data?.middlemen, 'middlemanId');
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
 * Fetches vendor bank payment details strictly for an order owned by the authenticated Customer.
 * Keeps full account number in memory only (never stored in browser storage).
 */
export async function fetchCustomerOrderPaymentDetails(orderId) {
  if (!orderId) return null;
  try {
    const response = await api.get(CUSTOMER_ORDER_PAYMENT_DETAILS_PATH(orderId));
    const body = response.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to load order payment details.');
    }
    return body?.data || null;
  } catch (err) {
    const status = err?.response?.status || err?.status;
    if (status === 404 || status === 405 || status === 501) {
      return null;
    }
    throw parseCustomerApiError(err, 'Unable to load order payment details.');
  }
}

/**
 * Submits or updates a UTR / transaction reference for an existing UPI or Bank Transfer order.
 */
export async function submitCustomerOrderPaymentReferenceApi(
  orderId,
  { paymentMethod, transactionReference, transactionDate } = {}
) {
  const cleanRef = String(transactionReference || '').trim();
  if (!isValidUtrReference(cleanRef)) {
    throw new Error('Enter a valid 6 to 40 character alphanumeric UTR / transaction reference.');
  }

  try {
    const payload = {
      ...(paymentMethod ? { paymentMethod } : {}),
      transactionReference: cleanRef,
      ...(transactionDate ? { transactionDate } : {}),
    };
    const response = await api.post(CUSTOMER_ORDER_PAYMENT_REF_PATH(orderId), payload);
    const body = response.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to submit payment reference.');
    }
    return body?.data || null;
  } catch (err) {
    const status = err?.response?.status || err?.status;
    if (status === 404 || status === 405 || status === 501) {
      throw new Error(
        'Payment reference submission is not yet available on the backend server.'
      );
    }
    throw parseCustomerApiError(err, 'Failed to submit payment reference.');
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

