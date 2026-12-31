import api from '../API/Config';

const BASE = '/api/v1/customer/reviews';

export const customerReviewApi = {
  createReview: (payload) => api.post(BASE, payload).then((r) => r.data),
  updateReview: (reviewId, payload) => api.put(`${BASE}/${reviewId}`, payload).then((r) => r.data),
  deleteReview: (reviewId) => api.delete(`${BASE}/${reviewId}`).then((r) => r.data),
  getMyReviews: () => api.get(`${BASE}/my-reviews`).then((r) => r.data),
  getPendingReviews: () => api.get(`${BASE}/pending`).then((r) => r.data),
  getProductReviews: (productId, params) => api.get(`${BASE}/products/${productId}`, { params }).then((r) => r.data),
  getProductSummary: (productId, params) => api.get(`${BASE}/products/${productId}/summary`, { params }).then((r) => r.data),
  getBulkSummaries: () => api.post(`${BASE}/products/bulk-summary`).then((r) => r.data),
  toggleHelpful: (reviewId) => api.post(`${BASE}/${reviewId}/helpful`).then((r) => r.data),
  removeHelpful: (reviewId) => api.delete(`${BASE}/${reviewId}/helpful`).then((r) => r.data),
  uploadImages: (reviewId, files) => {
    const form = new FormData();
    files.forEach((f) => form.append('files', f));
    return api.post(`${BASE}/${reviewId}/images`, form, {
      headers: { 'Content-Type': 'multipart/form-data' },
    }).then((r) => r.data);
  },
};

export default customerReviewApi;
