import api from '../API/Config';
import { CentralizedTransactions } from '../API/Endpoints';

const unpack = (response) => {
  const payload = response?.data;
  if (payload && typeof payload === 'object' && 'data' in payload) {
    return payload.data;
  }
  return payload;
};

export const fetchCentralizedTransactionsApi = async (params = {}) => {
  const cleanParams = {};
  Object.entries(params).forEach(([key, value]) => {
    if (value !== undefined && value !== null && value !== '' && value !== 'All' && value !== 'ALL') {
      cleanParams[key] = value;
    }
  });
  const response = await api.get(CentralizedTransactions.list.url, { params: cleanParams });
  return unpack(response);
};

export const fetchCentralizedTransactionByIdApi = async (transactionId) => {
  const response = await api.get(CentralizedTransactions.byId(transactionId).url);
  return unpack(response);
};
