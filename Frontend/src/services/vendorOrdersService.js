/**
 * Vendor Order Management API Service
 *
 * Strictly integrates with existing backend endpoints under /api/v1/vendor/orders:
 * - GET  /api/v1/vendor/orders
 * - GET  /api/v1/vendor/orders/summary
 * - GET  /api/v1/vendor/orders/{id}
 * - PUT  /api/v1/vendor/orders/{id}/status
 * - POST /api/v1/vendor/orders/{id}/cancel
 *
 * Reuses the existing authenticated API client (src/API/Config.js) and
 * endpoint definitions (src/API/Endpoints.js). Never invents endpoints,
 * payloads, or fallback mock data.
 */

import api from '../API/Config';
import Endpoints from '../API/Endpoints';
import { mapVendorOrderDto } from './vendorApiService';

export const NEW_ORDER_STATUSES = ['New', 'Pending', 'Confirmed'];
export const ACCEPTED_ORDER_STATUSES = [
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];
export const REJECTED_ORDER_STATUSES = ['Cancelled'];

export const MAX_REJECTION_REASON_LENGTH = 500;

function extractOrderApiError(err, fallback = 'Order request failed. Please try again.') {
  const status = err?.response?.status ?? null;
  const data = err?.response?.data;

  if (status === 401) {
    return 'Your vendor session has expired or is unauthorized. Please log in again.';
  }
  if (status === 403) {
    return (
      data?.message ||
      'You are not authorized to access or modify this order.'
    );
  }

  if (typeof data === 'string' && data.trim()) return data.trim();
  if (Array.isArray(data?.errors) && data.errors.length > 0) {
    const first = data.errors.find(Boolean);
    if (first) return String(first);
  }
  if (data?.errors && typeof data.errors === 'object' && !Array.isArray(data.errors)) {
    const first = Object.values(data.errors).flat().find(Boolean);
    if (first) return String(first);
  }
  if (data?.message) return String(data.message);
  if (data?.title) return String(data.title);
  return err?.message || fallback;
}

function buildApiError(err, fallback) {
  const error = new Error(extractOrderApiError(err, fallback));
  error.status = err?.response?.status ?? null;
  error.original = err;
  return error;
}

export function resolveBackendOrderId(orderOrId) {
  if (orderOrId && typeof orderOrId === 'object') {
    if (orderOrId.rawId !== null && orderOrId.rawId !== undefined && orderOrId.rawId !== '') {
      return String(orderOrId.rawId);
    }
    const candidate = orderOrId.orderCode || orderOrId.id || '';
    const match = String(candidate).match(/(\d+)$/);
    return match ? match[1] : String(candidate);
  }
  const match = String(orderOrId ?? '').match(/(\d+)$/);
  return match ? match[1] : String(orderOrId ?? '');
}

export function isNewVendorOrder(order) {
  return NEW_ORDER_STATUSES.includes(order?.orderStatus);
}

export function isAcceptedVendorOrder(order) {
  return ACCEPTED_ORDER_STATUSES.includes(order?.orderStatus);
}

export function isRejectedVendorOrder(order) {
  return REJECTED_ORDER_STATUSES.includes(order?.orderStatus);
}

export function partitionVendorOrders(orders = []) {
  const list = Array.isArray(orders) ? orders : [];
  const newOrders = [];
  const acceptedOrders = [];
  const rejectedOrders = [];

  for (const order of list) {
    if (isNewVendorOrder(order)) {
      newOrders.push(order);
    } else if (isAcceptedVendorOrder(order)) {
      acceptedOrders.push(order);
    } else if (isRejectedVendorOrder(order)) {
      rejectedOrders.push(order);
    }
  }

  return { newOrders, acceptedOrders, rejectedOrders };
}

export function getOrderAcceptanceInfo(order) {
  if (!order || !isAcceptedVendorOrder(order)) return null;
  const timeline = Array.isArray(order.timeline) ? order.timeline : [];
  const processingEntry = timeline.find(
    (entry) => String(entry?.status || '').toLowerCase() === 'processing'
  );
  if (processingEntry) {
    return {
      timestamp: processingEntry.timestamp || processingEntry.eventAt || null,
      note: processingEntry.note || null,
    };
  }
  if (order.updatedAt) {
    return {
      timestamp: order.updatedAt,
      note: null,
    };
  }
  return null;
}

export function getOrderRejectionInfo(order) {
  if (!order || !isRejectedVendorOrder(order)) return null;
  const timeline = Array.isArray(order.timeline) ? order.timeline : [];
  const cancelEntry = [...timeline]
    .reverse()
    .find((entry) => String(entry?.status || '').toLowerCase() === 'cancelled');

  return {
    reason: order.cancelReason || order.cancellationReason || '',
    timestamp: cancelEntry?.timestamp || cancelEntry?.eventAt || order.updatedAt || null,
    note: cancelEntry?.note || null,
  };
}

/**
 * Fetch the authenticated vendor's orders from GET /api/v1/vendor/orders.
 * Strictly relies on backend data and throws meaningful errors on failure.
 */
export async function fetchVendorOrdersStrict(params = {}) {
  try {
    const queryParams = {};
    if (params.search && String(params.search).trim()) queryParams.search = String(params.search).trim();
    if (params.status) queryParams.status = params.status;
    if (params.otpStatus) queryParams.otpStatus = params.otpStatus;
    if (params.paymentStatus) queryParams.paymentStatus = params.paymentStatus;
    if (params.customerUserId) queryParams.customerUserId = params.customerUserId;
    if (params.customerCode) queryParams.customerCode = params.customerCode;
    if (params.product) queryParams.product = params.product;
    if (params.datePreset) queryParams.datePreset = params.datePreset;
    if (params.from) queryParams.from = params.from;
    if (params.to) queryParams.to = params.to;
    if (params.page) queryParams.page = params.page;
    if (params.pageSize) queryParams.pageSize = params.pageSize;

    const res = await api.get(Endpoints.VendorOrders.getAll, { params: queryParams });
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to load vendor orders.');
    }

    const payload = body?.data ?? body ?? {};
    const rawItems = Array.isArray(payload)
      ? payload
      : Array.isArray(payload?.items)
      ? payload.items
      : [];

    return {
      items: rawItems.map((item) => mapVendorOrderDto(item)),
      total: Number(payload?.total ?? rawItems.length),
      page: Number(payload?.page ?? 1),
      pageSize: Number(payload?.pageSize ?? rawItems.length),
    };
  } catch (err) {
    throw buildApiError(err, 'Unable to load customer orders from the server.');
  }
}

/**
 * Fetch pipeline KPI summary from GET /api/v1/vendor/orders/summary.
 */
export async function fetchVendorOrdersSummaryStrict() {
  try {
    const res = await api.get(Endpoints.VendorOrders.summary);
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to load order summary.');
    }
    return body?.data ?? body ?? null;
  } catch (err) {
    throw buildApiError(err, 'Unable to load order summary from the server.');
  }
}

/**
 * Fetch complete order details from GET /api/v1/vendor/orders/{id}.
 */
export async function fetchVendorOrderDetailsStrict(orderOrId) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) {
    throw new Error('A valid order ID is required to load order details.');
  }
  try {
    const res = await api.get(Endpoints.VendorOrders.getById(cleanId));
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Order not found.');
    }
    const dto = body?.data ?? body;
    if (!dto || typeof dto !== 'object') {
      throw new Error('Order details were not returned by the server.');
    }
    return mapVendorOrderDto(dto);
  } catch (err) {
    throw buildApiError(err, 'Unable to load order details from the server.');
  }
}

/**
 * Accept a pending order using PUT /api/v1/vendor/orders/{id}/status.
 *
 * Backend transition rules (sp_vp_order_update_status):
 * - Confirmed -> Processing (accepts the verified customer order into vendor fulfilment)
 * - New -> Confirmed (backend enforces OTP verification first and returns HTTP 409 if pending)
 */
export async function acceptVendorOrderApi(order) {
  if (!order) {
    throw new Error('Order selection is required.');
  }
  if (!isNewVendorOrder(order)) {
    throw new Error(`Order ${order.id} is already "${order.orderStatus}" and cannot be accepted again.`);
  }

  const cleanId = resolveBackendOrderId(order);
  if (!cleanId) {
    throw new Error('Invalid order identifier.');
  }

  try {
    const res = await api.put(Endpoints.VendorOrders.accept(cleanId));
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to accept order.');
    }
    const dto = body?.data ?? body;
    return dto ? mapVendorOrderDto(dto, order) : null;
  } catch (err) {
    throw buildApiError(err, `Failed to accept order ${order.id}.`);
  }
}

/**
 * Reject a pending order using PUT /api/v1/vendor/orders/{id}/reject
 * with exact CancelOrderRequest body: { reason }.
 */
export async function rejectVendorOrderApi(order, reason) {
  if (!order) {
    throw new Error('Order selection is required.');
  }
  if (!isNewVendorOrder(order)) {
    throw new Error(`Order ${order.id} is already "${order.orderStatus}" and cannot be rejected.`);
  }

  const trimmedReason = String(reason || '').trim();
  if (!trimmedReason) {
    throw new Error('Please enter a rejection reason.');
  }
  if (trimmedReason.length > MAX_REJECTION_REASON_LENGTH) {
    throw new Error(`Rejection reason cannot exceed ${MAX_REJECTION_REASON_LENGTH} characters.`);
  }

  const cleanId = resolveBackendOrderId(order);
  if (!cleanId) {
    throw new Error('Invalid order identifier.');
  }

  try {
    const res = await api.put(Endpoints.VendorOrders.reject(cleanId), {
      reason: trimmedReason,
    });
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to reject order.');
    }
    const dto = body?.data ?? body;
    return dto ? mapVendorOrderDto(dto, order) : null;
  } catch (err) {
    throw buildApiError(err, `Failed to reject order ${order.id}.`);
  }
}

export async function fetchVendorOrderDispatch(orderOrId) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) {
    throw new Error('Invalid order identifier.');
  }
  try {
    const res = await api.get(Endpoints.VendorOrders.getDispatch(cleanId));
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to fetch dispatch details.');
    }
    return body?.data ?? null;
  } catch (err) {
    throw buildApiError(err, 'Failed to fetch dispatch details.');
  }
}

export async function saveVendorOrderDispatch(orderOrId, payload) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) {
    throw new Error('Invalid order identifier.');
  }
  try {
    const res = await api.put(Endpoints.VendorOrders.saveDispatch(cleanId), payload);
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to save dispatch details.');
    }
    return body?.data ?? body;
  } catch (err) {
    throw buildApiError(err, 'Failed to save dispatch details.');
  }
}

export async function updateVendorOrderDispatchStatus(orderOrId, status) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) {
    throw new Error('Invalid order identifier.');
  }
  try {
    const res = await api.put(Endpoints.VendorOrders.updateDispatchStatus(cleanId), { status });
    const body = res?.data;
    if (body && body.success === false) {
      throw new Error(body.message || 'Failed to update shipment status.');
    }
    return body?.data ?? body;
  } catch (err) {
    throw buildApiError(err, 'Failed to update shipment status.');
  }
}

export async function startVendorOrderTracking(orderOrId) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) throw new Error('Invalid order identifier.');
  try {
    const res = await api.post(Endpoints.VendorOrders.startTracking(cleanId));
    return res?.data?.data ?? res?.data;
  } catch (err) {
    throw buildApiError(err, 'Failed to start live tracking.');
  }
}

export async function pauseVendorOrderTracking(orderOrId) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) throw new Error('Invalid order identifier.');
  try {
    const res = await api.post(Endpoints.VendorOrders.pauseTracking(cleanId));
    return res?.data?.data ?? res?.data;
  } catch (err) {
    throw buildApiError(err, 'Failed to pause live tracking.');
  }
}

export async function resumeVendorOrderTracking(orderOrId) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) throw new Error('Invalid order identifier.');
  try {
    const res = await api.post(Endpoints.VendorOrders.resumeTracking(cleanId));
    return res?.data?.data ?? res?.data;
  } catch (err) {
    throw buildApiError(err, 'Failed to resume live tracking.');
  }
}

export async function stopVendorOrderTracking(orderOrId) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) throw new Error('Invalid order identifier.');
  try {
    const res = await api.post(Endpoints.VendorOrders.stopTracking(cleanId));
    return res?.data?.data ?? res?.data;
  } catch (err) {
    throw buildApiError(err, 'Failed to stop live tracking.');
  }
}

export async function pushVendorOrderTrackingLocation(orderOrId, payload) {
  const cleanId = resolveBackendOrderId(orderOrId);
  if (!cleanId) throw new Error('Invalid order identifier.');
  try {
    const res = await api.post(Endpoints.VendorOrders.pushTrackingLocation(cleanId), payload);
    return res?.data?.data ?? res?.data;
  } catch (err) {
    throw buildApiError(err, 'Failed to send GPS location.');
  }
}
