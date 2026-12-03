import api from '../API/Config';
import Endpoints from '../API/Endpoints';

export async function fetchFarmerMarketPricesApi(params = {}) {
  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getAll, { params });
    const body = response?.data;
    const data = body?.data ?? body;
    const items = Array.isArray(data?.items) ? data.items : Array.isArray(data) ? data : null;

    if (!items) {
      throw new Error('Market prices response did not contain a valid list.');
    }

    return items;
  } catch (error) {
    throw new Error(error?.response?.data?.message || error?.message || 'Failed to load market prices.');
  }
}
