import api from '../API/Config';
import Endpoints from '../API/Endpoints';

function unwrapApiData(response, fallbackMessage) {
  const body = response?.data;
  if (body && body.success === false) {
    throw new Error(body.message || fallbackMessage);
  }
  return body?.data ?? body;
}

export async function fetchFarmerMarketPriceStatesApi() {
  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getStates);
    const data = unwrapApiData(response, 'Failed to load available states.');
    return Array.isArray(data) ? data : [];
  } catch (error) {
    throw new Error(error?.response?.data?.message || error?.message || 'Failed to load available states.');
  }
}

export async function fetchFarmerMarketPriceCommoditiesApi(state = '') {
  try {
    const params = {};
    if (state && state !== 'All') {
      params.state = state;
    }
    const response = await api.get(Endpoints.FarmerMarketPrices.getCommodities, { params });
    const data = unwrapApiData(response, 'Failed to load available commodities.');
    return Array.isArray(data) ? data : [];
  } catch (error) {
    throw new Error(error?.response?.data?.message || error?.message || 'Failed to load available commodities.');
  }
}

export async function fetchFarmerMarketPricesApi(params = {}) {
  try {
    const cleanParams = {};
    if (params.state && params.state !== 'All') cleanParams.state = params.state;
    if (params.search) cleanParams.search = params.search;
    if (params.category && params.category !== 'All Commodities') cleanParams.category = params.category;
    if (params.page) cleanParams.page = params.page;
    if (params.limit) cleanParams.limit = params.limit;

    const response = await api.get(Endpoints.FarmerMarketPrices.getAll, { params: cleanParams });
    const data = unwrapApiData(response, 'Failed to load market prices.');
    const items = Array.isArray(data?.items) ? data.items : Array.isArray(data) ? data : null;

    if (!items) {
      throw new Error('Market prices response did not contain a valid list.');
    }

    return items;
  } catch (error) {
    throw new Error(error?.response?.data?.message || error?.message || 'Failed to load market prices.');
  }
}

export async function fetchFarmerMarketPriceByIdApi(id) {
  if (!id) throw new Error('Market price ID is required.');
  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getById(id));
    return unwrapApiData(response, 'Failed to load market price details.');
  } catch (error) {
    throw new Error(error?.response?.data?.message || error?.message || 'Failed to load market price details.');
  }
}

export async function fetchFarmerMarketPriceChartApi(id) {
  if (!id) throw new Error('Market price ID is required.');
  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getChart(id));
    return unwrapApiData(response, 'Failed to load historical price chart.');
  } catch (error) {
    throw new Error(error?.response?.data?.message || error?.message || 'Failed to load historical price chart.');
  }
}
