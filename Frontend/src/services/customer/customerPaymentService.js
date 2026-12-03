/**
 * Customer Payment API Service
 * Endpoint paths (confirmed from CustomerOrdersController.cs):
 * - GET  /api/v1/customer/orders/{id}/payment-details
 * - POST /api/v1/customer/orders/{id}/payment-reference
 */

import api from '../../API/Config';
import Endpoints from '../../API/Endpoints';
import { parseCustomerApiError } from './customerMarketplaceService';

/**
 * Loads vendor payment options for cart vendors when supported by the backend.
 * Returns a safe unavailable descriptor when no pre-order payment-options endpoint exists,
 * so the cart UI never crashes or fabricates bank details.
 */
export async function fetchCustomerCartPaymentOptions(vendorIds = []) {
  const cleanIds = Array.from(
    new Set(
      (vendorIds || [])
        .map((id) => Number(id))
        .filter((id) => Number.isFinite(id) && id > 0)
    )
  );
  if (cleanIds.length === 0) {
    return { available: false, vendors: {}, errorMessage: '' };
  }
  return {
    available: false,
    vendors: {},
    errorMessage: '',
  };
}

export async function fetchCustomerOrderPaymentDetailsApi(orderId) {
  if (!orderId) {
    throw new Error('Order identifier is required.');
  }
  try {
    const base = Endpoints.CUSTOMER_ORDERS.BY_ID(encodeURIComponent(String(orderId)));
    const response = await api.get(`${base}/payment-details`);
    const body = response.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to load order payment details.');
    }
    return body?.data ?? null;
  } catch (err) {
    throw parseCustomerApiError(err, 'Failed to load order payment details.');
  }
}

export async function submitCustomerOrderPaymentReferenceApi(
  orderId,
  { paymentMethod, transactionReference, transactionDate } = {}
) {
  if (!orderId) {
    throw new Error('Order identifier is required.');
  }
  const cleanRef = String(transactionReference || '').trim();
  if (!cleanRef) {
    throw new Error('Transaction / UTR reference is required.');
  }
  try {
    const base = Endpoints.CUSTOMER_ORDERS.BY_ID(encodeURIComponent(String(orderId)));
    const payload = {
      paymentMethod: paymentMethod || 'UPI',
      transactionReference: cleanRef,
      transactionDate: transactionDate
        ? new Date(transactionDate).toISOString()
        : new Date().toISOString(),
    };
    const response = await api.post(`${base}/payment-reference`, payload);
    const body = response.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to submit payment reference.');
    }
    return body?.data ?? body;
  } catch (err) {
    throw parseCustomerApiError(err, 'Failed to submit payment reference.');
  }
}
