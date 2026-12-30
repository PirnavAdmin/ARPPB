import api from '../API/Config';

const BASE = '/api/v1/pos';

function unwrap(res) {
  const body = res?.data;
  if (body && typeof body === 'object' && 'success' in body) {
    if (!body.success) throw new Error(body.message || 'POS request failed.');
    return body.data;
  }
  return body;
}

export const posService = {
  getSession: () => api.get(`${BASE}/session`).then(unwrap),
  createStore: (payload) => api.post(`${BASE}/stores`, payload).then(unwrap),
  getStores: () => api.get(`${BASE}/stores`).then(unwrap),
  getDashboard: () => api.get(`${BASE}/dashboard`).then(unwrap),
  getCategories: () => api.get(`${BASE}/categories`).then(unwrap),
  getProducts: (params) => api.get(`${BASE}/products`, { params }).then(unwrap),
  getProductByBarcode: (barcode) => api.get(`${BASE}/products/barcode/${encodeURIComponent(barcode)}`).then(unwrap),
  searchCustomers: (search) => api.get(`${BASE}/customers`, { params: { search } }).then(unwrap),
  createCustomer: (payload) => api.post(`${BASE}/customers`, payload).then(unwrap),
  checkout: (payload) => api.post(`${BASE}/checkout`, payload).then(unwrap),
  getOrders: (params) => api.get(`${BASE}/orders`, { params }).then(unwrap),
  getOrderById: (id) => api.get(`${BASE}/orders/${encodeURIComponent(id)}`).then(unwrap),
  addPayment: (orderId, payload) => api.post(`${BASE}/orders/${orderId}/payments`, payload).then(unwrap),
  verifyPayment: (paymentId) => api.post(`${BASE}/payments/${paymentId}/verify`).then(unwrap),
  rejectPayment: (paymentId, reason) => api.post(`${BASE}/payments/${paymentId}/reject`, { reason }).then(unwrap),
  getReturns: () => api.get(`${BASE}/returns`).then(unwrap),
  createReturn: (payload) => api.post(`${BASE}/returns`, payload).then(unwrap),
  getPendingPricing: () => api.get(`${BASE}/pending-pricing`).then(unwrap),
  getPendingPricingSummary: () => api.get(`${BASE}/pending-pricing/summary`).then(unwrap),
  activatePendingPricing: (id, payload) => api.post(`${BASE}/pending-pricing/${id}/activate`, payload).then(unwrap),
  getRetailProducts: (search) => api.get(`${BASE}/retail-products`, { params: { search } }).then(unwrap),
  createRetailProduct: (payload) => api.post(`${BASE}/retail-products`, payload).then(unwrap),
  confirmBulkImport: (rows) => api.post(`${BASE}/products/import/confirm`, rows).then(unwrap),
};

export default posService;
