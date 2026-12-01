import api from '../API/Config';
import Endpoints from '../API/Endpoints';

function getResponseData(response) {
  const body = response?.data;
  return body?.data ?? body;
}

function getList(data, property) {
  const list = Array.isArray(data?.items)
    ? data.items
    : Array.isArray(data?.[property])
      ? data[property]
      : Array.isArray(data)
        ? data
        : null;

  if (!list) {
    throw new Error('Market prices response did not contain a valid list.');
  }

  return list;
}

function getErrorMessage(error, fallback) {
  return error?.response?.data?.message || error?.message || fallback;
}

export async function fetchFarmerMarketPricesApi(params = {}) {
  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getAll, { params });
    return getList(getResponseData(response), 'prices');
  } catch (error) {
    throw new Error(getErrorMessage(error, 'Failed to load market prices.'));
  }
}

export async function fetchFarmerMarketPriceStatesApi() {
  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getStates);
    return getList(getResponseData(response), 'states');
  } catch (error) {
    throw new Error(getErrorMessage(error, 'Failed to load market-price states.'));
  }
}

export async function fetchFarmerMarketPriceCommoditiesApi(params = {}) {
  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getCommodities, { params });
    return getList(getResponseData(response), 'commodities');
  } catch (error) {
    throw new Error(getErrorMessage(error, 'Failed to load market-price commodities.'));
  }
}

export async function fetchFarmerMarketPriceByIdApi(id) {
  if (!id) throw new Error('Market price ID is required.');

  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getById(id));
    const data = getResponseData(response);
    if (!data || typeof data !== 'object') {
      throw new Error('Market price details response was invalid.');
    }
    return data;
  } catch (error) {
    throw new Error(getErrorMessage(error, 'Failed to load market-price details.'));
  }
}

export async function fetchFarmerMarketPriceChartApi(id) {
  if (!id) throw new Error('Market price ID is required.');

  try {
    const response = await api.get(Endpoints.FarmerMarketPrices.getChart(id));
    const data = getResponseData(response);
    if (!data || typeof data !== 'object') {
      throw new Error('Market-price chart response was invalid.');
    }
    return data;
  } catch (error) {
    throw new Error(getErrorMessage(error, 'Failed to load market-price chart.'));
  }
}
