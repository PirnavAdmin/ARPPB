import api from '../API/Config';
import Endpoints from '../API/Endpoints';

/**
 * Middleman Purchase API Service
 * Handles live synchronization between React frontend and Middleman Purchase endpoints:
 * - GET  /api/v1/middleman/purchases
 * - POST /api/v1/middleman/purchases
 * - GET  /api/v1/middleman/purchases/{id}
 */

export function mapMiddlemanPurchaseDto(dto = {}, existing = {}) {
  if (!dto || typeof dto !== 'object') return existing;
  const rawId = dto.id ?? dto.purchaseId ?? existing.id ?? null;
  const purchaseId =
    dto.purchaseCode ||
    (typeof dto.purchaseId === 'string' && dto.purchaseId.startsWith('PUR')
      ? dto.purchaseId
      : rawId
      ? `PUR-${String(rawId).padStart(4, '0')}`
      : existing.purchaseId || 'PUR-0001');

  const quantity = Number(dto.quantity ?? existing.quantity ?? 0);
  const rate = Number(dto.rate ?? dto.pricePerQuintal ?? dto.pricePerUnit ?? existing.rate ?? 0);
  const subtotal = Number(dto.subtotal ?? quantity * rate);
  const transportation = Number(
    dto.transportation ?? dto.transportationCharges ?? existing.transportation ?? 0
  );
  const loading = Number(dto.loading ?? dto.loadingCharges ?? existing.loading ?? 0);
  const otherCharges = Number(dto.otherCharges ?? existing.otherCharges ?? 0);
  const additionalCharges = Number(
    dto.additionalCharges ?? dto.totalLogisticsExpenses ?? transportation + loading + otherCharges
  );
  const farmerPayableAmount = Number(dto.farmerPayableAmount ?? subtotal);
  const totalAmount = Number(
    dto.totalAmount ?? dto.totalLandedCost ?? subtotal + additionalCharges
  );
  const paidAmount = Number(dto.paidAmount ?? dto.farmerPayment?.paidAmount ?? existing.paidAmount ?? 0);
  const outstandingAmount =
    dto.outstandingAmount !== undefined && dto.outstandingAmount !== null
      ? Number(dto.outstandingAmount)
      : Math.max(0, farmerPayableAmount - paidAmount);
  const paymentStatus =
    dto.paymentStatus ||
    dto.farmerPayment?.paymentStatus ||
    (outstandingAmount <= 0.001 && farmerPayableAmount > 0
      ? 'Paid'
      : paidAmount > 0
      ? 'Partially Paid'
      : 'Unpaid');
  const logisticsPayments = Array.isArray(dto.logisticsPayments)
    ? dto.logisticsPayments
    : Array.isArray(existing.logisticsPayments)
    ? existing.logisticsPayments
    : [];
  const logisticsPaidAmount = Number(
    dto.logisticsPaidAmount ??
      logisticsPayments.reduce((s, x) => s + (Number(x.paidAmount) || 0), 0)
  );
  const logisticsOutstandingAmount = Number(
    dto.logisticsOutstandingAmount ??
      logisticsPayments.reduce((s, x) => s + (Number(x.outstandingAmount) || 0), 0)
  );
  const logisticsPaymentStatus =
    dto.logisticsPaymentStatus ||
    (additionalCharges <= 0
      ? 'No Expenses'
      : logisticsOutstandingAmount <= 0.001
      ? 'Paid'
      : logisticsPaidAmount > 0
      ? 'Partially Paid'
      : 'Unpaid');
  const farmerPayment = dto.farmerPayment || existing.farmerPayment || null;
  const paymentHistory = Array.isArray(dto.paymentHistory)
    ? dto.paymentHistory
    : existing.paymentHistory || [];

  return {
    ...existing,
    id: rawId,
    purchaseId,
    farmerId:
      dto.farmerCode ||
      dto.farmerId ||
      existing.farmerId ||
      'FAR-0001',
    farmerName: dto.farmerName || existing.farmerName || '',
    farmerMobile: dto.farmerMobile || dto.mobile || existing.farmerMobile || '',
    farmerLocation: dto.farmerLocation || dto.pickupLocation || existing.farmerLocation || '',
    cropName: dto.cropName || dto.crop || existing.cropName || '',
    variety: dto.variety || dto.cropVariety || existing.variety || 'Standard',
    quantity,
    unit: dto.unit || existing.unit || 'Quintal',
    rate,
    subtotal,
    farmerPayableAmount,
    transportation,
    loading,
    otherCharges,
    additionalCharges,
    totalLogisticsExpenses: additionalCharges,
    totalAmount,
    totalLandedCost: totalAmount,
    paidAmount,
    outstandingAmount,
    paymentStatus,
    farmerPayment,
    logisticsPayments,
    logisticsPaidAmount,
    logisticsOutstandingAmount,
    logisticsPaymentStatus,
    paymentHistory,
    averageCostPerUnit:
      quantity > 0 ? Number((totalAmount / quantity).toFixed(2)) : rate,
    quality: dto.quality || dto.qualityGrade || existing.quality || 'Grade A',
    purchaseDate: dto.purchaseDate
      ? String(dto.purchaseDate).slice(0, 10)
      : existing.purchaseDate || new Date().toISOString().slice(0, 10),
    expectedPaymentDate: dto.expectedPaymentDate
      ? String(dto.expectedPaymentDate).slice(0, 10)
      : existing.expectedPaymentDate || '',
    pickupLocation: dto.pickupLocation || existing.pickupLocation || '',
    deliveryDate: dto.deliveryDate
      ? String(dto.deliveryDate).slice(0, 10)
      : existing.deliveryDate || '',
    otpStatus: dto.otpStatus || existing.otpStatus || 'Pending',
    confirmationDate: dto.confirmationDate || existing.confirmationDate || null,
    status: dto.status || existing.status || 'Pending Confirmation',
    notes: dto.notes ?? existing.notes ?? '',
  };
}

export async function fetchMiddlemanPurchasesApi(params = {}) {
  try {
    const effectiveParams = { pageSize: 1000, page: 1, ...params };
    const res = await api.get(Endpoints.MiddlemanPurchases.getAll, { params: effectiveParams });
    const data = res.data?.data ?? res.data;
    const list = Array.isArray(data?.items)
      ? data.items
      : Array.isArray(data?.purchases)
      ? data.purchases
      : Array.isArray(data)
      ? data
      : [];
    return list.map((item) => mapMiddlemanPurchaseDto(item));
  } catch (err) {
    console.error('fetchMiddlemanPurchasesApi error:', err);
    throw err;
  }
}

export async function fetchMiddlemanPurchaseByIdApi(id) {
  if (!id) return null;
  try {
    const res = await api.get(Endpoints.MiddlemanPurchases.getById(id));
    const dto = res.data?.data ?? res.data;
    return dto ? mapMiddlemanPurchaseDto(dto) : null;
  } catch (err) {
    console.warn('fetchMiddlemanPurchaseByIdApi fallback:', err?.message || err);
    return null;
  }
}

export async function createMiddlemanPurchaseApi(purchaseData = {}) {
  try {
    const res = await api.post(Endpoints.MiddlemanPurchases.create, buildPurchaseRequestBody(purchaseData));
    const dto = res.data?.data ?? res.data;
    return dto ? mapMiddlemanPurchaseDto(dto, purchaseData) : null;
  } catch (err) {
    console.error('createMiddlemanPurchaseApi error:', err);
    throw err;
  }
}

export async function updateMiddlemanPurchaseApi(id, purchaseData = {}) {
  if (!id) return null;
  try {
    const res = await api.put(Endpoints.MiddlemanPurchases.update(id), buildPurchaseRequestBody(purchaseData));
    const dto = res.data?.data ?? res.data;
    return dto ? mapMiddlemanPurchaseDto(dto, purchaseData) : null;
  } catch (err) {
    console.error('updateMiddlemanPurchaseApi error:', err);
    throw err;
  }
}

export async function deleteMiddlemanPurchaseApi(id) {
  if (!id) return false;
  await api.delete(Endpoints.MiddlemanPurchases.delete(id));
  return true;
}

function buildPurchaseRequestBody(purchaseData = {}) {
  const quantity = Number(purchaseData.quantity) || 0;
  const rate = Number(purchaseData.rate) || 0;
  const subtotal = Number((quantity * rate).toFixed(2));
  return {
    farmerId: purchaseData.farmerId,
    farmerName: purchaseData.farmerName,
    farmerMobile: purchaseData.farmerMobile,
    farmerLocation: purchaseData.farmerLocation || purchaseData.pickupLocation,
    cropName: purchaseData.cropName,
    variety: purchaseData.variety || 'Standard',
    quality: purchaseData.quality || 'Grade A',
    qualityGrade: purchaseData.quality || 'Grade A',
    quantity,
    unit: purchaseData.unit || 'Quintal',
    rate,
    pricePerQuintal: rate,
    transportation: 0,
    transportationCharges: 0,
    loading: 0,
    loadingCharges: 0,
    otherCharges: 0,
    totalAmount: subtotal,
    purchaseDate: purchaseData.purchaseDate || new Date().toISOString().slice(0, 10),
    expectedPaymentDate: purchaseData.expectedPaymentDate || null,
    pickupLocation: purchaseData.pickupLocation || null,
    deliveryDate: purchaseData.deliveryDate || null,
    notes: purchaseData.notes || null,
    farmerPayment: purchaseData.farmerPayment
      ? {
          paymentStatus: purchaseData.farmerPayment.paymentStatus || 'Pending',
          paymentDate: purchaseData.farmerPayment.paymentDate || null,
          paymentMode: purchaseData.farmerPayment.paymentMode || 'Bank Transfer (NEFT/RTGS)',
        }
      : null,
    logisticsAllocations: null,
    isDraft: Boolean(purchaseData.isDraft),
  };
}
