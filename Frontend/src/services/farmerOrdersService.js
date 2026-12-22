import api from '../API/Config';
import { FarmerOrders } from '../API/Endpoints';

const unwrap = (response) => {
  const body = response?.data;
  if (body && body.success === false) {
    throw new Error(body.message || 'Farmer orders request failed.');
  }
  return body?.data !== undefined ? body.data : body;
};

export async function getFarmerOrdersSummary(params = {}) {
  const response = await api.get(FarmerOrders.summary, { params });
  return unwrap(response);
}

export async function getFarmerOrdersFilters(params = {}) {
  const response = await api.get(FarmerOrders.filters, { params });
  return unwrap(response);
}

export async function getFarmerOrders(params = {}) {
  const response = await api.get(FarmerOrders.list, { params });
  return unwrap(response);
}

export async function getFarmerVendorOrders(params = {}) {
  const response = await api.get(FarmerOrders.vendors, { params });
  return unwrap(response);
}

export async function getFarmerMiddlemanOrders(params = {}) {
  const response = await api.get(FarmerOrders.middlemen, { params });
  return unwrap(response);
}

export async function getFarmerCustomerOrders(params = {}) {
  const response = await api.get(FarmerOrders.customers, { params });
  return unwrap(response);
}

export async function exportFarmerOrders(params = {}) {
  const response = await api.get(FarmerOrders.export, {
    params,
    responseType: 'blob',
  });
  return response.data;
}

export async function printFarmerOrders(params = {}) {
  const response = await api.get(FarmerOrders.print, { params });
  return unwrap(response);
}

export async function getFarmerOrderById(id) {
  const response = await api.get(FarmerOrders.byId(id));
  return unwrap(response);
}

export async function updateFarmerOrderStatus(id, status) {
  const response = await api.put(FarmerOrders.updateStatus(id), { status });
  return unwrap(response);
}

export async function acceptFarmerOrder(id) {
  const response = await api.put(FarmerOrders.accept(id));
  return unwrap(response);
}

export async function rejectFarmerOrder(id, reason) {
  const response = await api.put(FarmerOrders.reject(id), { reason });
  return unwrap(response);
}

export async function cancelFarmerOrder(id, reason) {
  const response = await api.post(FarmerOrders.cancel(id), { reason });
  return unwrap(response);
}

export async function getFarmerOrderPayments(id) {
  const response = await api.get(FarmerOrders.payments(id));
  return unwrap(response);
}

export async function verifyFarmerOrderPayment(id, attemptId) {
  const response = await api.post(FarmerOrders.verifyPayment(id, attemptId), {});
  return unwrap(response);
}

export async function rejectFarmerOrderPayment(id, attemptId, reason) {
  const response = await api.post(FarmerOrders.rejectPayment(id, attemptId), { reason });
  return unwrap(response);
}
