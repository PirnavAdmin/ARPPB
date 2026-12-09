import api from '../../API/Config';

const BASE_URL = '/api/v1/customer/farmer-cart';

export const customerFarmerCartService = {
  getFarmerCart: async () => {
    const response = await api.get(BASE_URL);
    return response.data;
  },

  addFarmerCartItem: async (farmerCropId, quantity = 1) => {
    const response = await api.post(`${BASE_URL}/items`, {
      farmerCropId,
      quantity,
    });
    return response.data;
  },

  updateFarmerCartQuantity: async (farmerCropId, quantity) => {
    const response = await api.put(`${BASE_URL}/items/${farmerCropId}`, {
      quantity,
    });
    return response.data;
  },

  removeFarmerCartItem: async (farmerCropId) => {
    const response = await api.delete(`${BASE_URL}/items/${farmerCropId}`);
    return response.data;
  },

  clearFarmerCart: async () => {
    const response = await api.delete(BASE_URL);
    return response.data;
  },

  checkoutFarmerCart: async (payload = {}) => {
    const response = await api.post(`${BASE_URL}/checkout`, payload);
    return response.data;
  },
};

export default customerFarmerCartService;

