import api from '../API/Config';
import Endpoints from '../API/Endpoints';

/**
 * Middleman Customer API Service
 * Handles live synchronization between React frontend and Middleman Customer & Customer Sales endpoints.
 */

export function mapMiddlemanCustomerDto(dto) {
  if (!dto) return null;
  return {
    id: dto.id || dto.customerId,
    customerId: dto.customerId || `CUS-${dto.id}`,
    name: dto.name || '',
    mobile: dto.mobile || '',
    email: dto.email || '',
    address: dto.address || '',
    district: dto.district || '',
    state: dto.state || 'Andhra Pradesh',
    pinCode: dto.pinCode || '',
    totalPurchases: Number(dto.totalPurchases || dto.orders || dto.totalOrders || 0),
    totalPurchaseValue: Number(dto.totalPurchaseValue || dto.totalValue || 0),
    outstandingReceivables: Number(dto.outstandingReceivables || 0),
    totalReceived: Number(dto.totalReceived || dto.amountReceived || 0),
    unpaidCount: Number(dto.unpaidCount || 0),
    partiallyPaidCount: Number(dto.partiallyPaidCount || 0),
    paidCount: Number(dto.paidCount || 0),
    status: dto.status || 'Active',
    notes: dto.notes || '',
    sourcePortal: dto.sourcePortal || 'Middleman Offline',
    createdAt: dto.createdAt || new Date().toISOString(),
  };
}

export function mapMiddlemanCustomerSaleDto(dto) {
  if (!dto) return null;
  const finalAmount = Number(dto.finalAmount ?? dto.totalAmount ?? 0);
  const paidAmount = Number(dto.paidAmount ?? 0);
  const outstandingAmount =
    dto.outstandingAmount !== undefined && dto.outstandingAmount !== null
      ? Number(dto.outstandingAmount)
      : Math.max(0, finalAmount - paidAmount);
  const paymentStatus =
    dto.paymentStatus ||
    (outstandingAmount <= 0.001 && finalAmount > 0
      ? 'Paid'
      : paidAmount > 0
      ? 'Partially Paid'
      : 'Unpaid');
  const paymentHistory = Array.isArray(dto.paymentHistory)
    ? dto.paymentHistory
    : [];
  const latestPaymentWithRef = [...paymentHistory]
    .reverse()
    .find((p) => p?.referenceNo || p?.referenceNumber || p?.utrNumber || p?.transactionReference);
  const resolvedUtr =
    dto.utrNumber ||
    dto.transactionReference ||
    dto.paymentReference ||
    dto.referenceNumber ||
    latestPaymentWithRef?.utrNumber ||
    latestPaymentWithRef?.transactionReference ||
    latestPaymentWithRef?.referenceNo ||
    latestPaymentWithRef?.referenceNumber ||
    '';

  return {
    id: dto.id || dto.saleId,
    saleId: dto.saleId || `CUS-SAL-${dto.id}`,
    customerId: dto.customerId || '',
    customerName: dto.customerName || 'Direct Customer',
    mobile: dto.mobile || '',
    cropName: dto.cropName || '',
    variety: dto.variety || 'Standard',
    qualityGrade: dto.qualityGrade || dto.quality || 'Grade A',
    quantity: Number(dto.quantity) || 0,
    unit: dto.unit || 'Quintal',
    price: Number(dto.rate) || 0,
    rate: Number(dto.rate) || 0,
    subtotal: Number(dto.subtotal) || 0,
    deliveryCharges: Number(dto.deliveryCharges) || 0,
    deliveryAddress: dto.deliveryAddress || '',
    finalAmount,
    totalAmount: finalAmount,
    paidAmount,
    outstandingAmount,
    paymentStatus,
    paymentMethod: dto.paymentMethod || latestPaymentWithRef?.paymentMode || '',
    utrNumber: resolvedUtr,
    transactionReference: resolvedUtr,
    transactionDate: dto.transactionDate || latestPaymentWithRef?.paymentDate || null,
    paymentHistory,
    salesDate: dto.salesDate ? dto.salesDate.slice(0, 10) : new Date().toISOString().slice(0, 10),
    expectedPaymentDate: dto.expectedPaymentDate ? dto.expectedPaymentDate.slice(0, 10) : null,
    expectedDeliveryDate: dto.expectedDeliveryDate ? dto.expectedDeliveryDate.slice(0, 10) : null,
    status: dto.status || (dto.otpStatus === 'Draft' ? 'Draft' : 'Pending Confirmation'),
    otpStatus: dto.otpStatus || 'Pending',
    confirmationDate: dto.confirmationDate || null,
    notes: dto.notes || '',
  };
}

export async function fetchMiddlemanCustomersApi(params = {}) {
  try {
    const effectiveParams = { pageSize: 1000, page: 1, ...params };
    const res = await api.get(Endpoints.MiddlemanCustomers.getAll, { params: effectiveParams });
    const data = res.data?.data;
    if (data && Array.isArray(data.items)) {
      return data.items.map(mapMiddlemanCustomerDto);
    }
    if (Array.isArray(data)) {
      return data.map(mapMiddlemanCustomerDto);
    }
    return [];
  } catch (err) {
    console.error('fetchMiddlemanCustomersApi error:', err);
    throw err;
  }
}

export async function fetchMiddlemanCustomerByIdApi(id) {
  try {
    const res = await api.get(Endpoints.MiddlemanCustomers.getById(id));
    const data = res.data?.data;
    return data ? mapMiddlemanCustomerDto(data) : null;
  } catch (err) {
    console.warn('fetchMiddlemanCustomerByIdApi fallback:', err?.message || err);
    return null;
  }
}

export async function registerMiddlemanCustomerApi(customerData) {
  try {
    const res = await api.post(Endpoints.MiddlemanCustomers.create, {
      name: customerData.name,
      mobile: customerData.mobile,
      email: customerData.email || null,
      address: customerData.address || null,
      district: customerData.district,
      state: customerData.state || 'Andhra Pradesh',
      pinCode: customerData.pinCode || null,
      notes: customerData.notes || null,
    });
    const data = res.data?.data;
    return data ? mapMiddlemanCustomerDto(data) : null;
  } catch (err) {
    console.error('registerMiddlemanCustomerApi error:', err);
    throw err;
  }
}

export async function updateMiddlemanCustomerApi(id, customerData) {
  try {
    const res = await api.put(Endpoints.MiddlemanCustomers.update(id), {
      name: customerData.name,
      mobile: customerData.mobile,
      email: customerData.email ?? '',
      address: customerData.address ?? '',
      district: customerData.district,
      state: customerData.state || 'Andhra Pradesh',
      pinCode: customerData.pinCode ?? '',
      status: customerData.status || 'Active',
      notes: customerData.notes ?? '',
    });
    const data = res.data?.data;
    return data ? mapMiddlemanCustomerDto(data) : null;
  } catch (err) {
    console.error('updateMiddlemanCustomerApi error:', err);
    throw err;
  }
}

export async function fetchMiddlemanCustomerSalesApi(params = {}) {
  try {
    const effectiveParams = { pageSize: 1000, page: 1, ...params };
    const res = await api.get(Endpoints.MiddlemanCustomerSales.getAll, { params: effectiveParams });
    const data = res.data?.data;
    if (data && Array.isArray(data.items)) {
      return data.items.map(mapMiddlemanCustomerSaleDto);
    }
    if (Array.isArray(data)) {
      return data.map(mapMiddlemanCustomerSaleDto);
    }
    return [];
  } catch (err) {
    console.error('fetchMiddlemanCustomerSalesApi error:', err);
    throw err;
  }
}

export async function fetchMiddlemanCustomerSaleByIdApi(id) {
  if (!id) return null;
  try {
    const res = await api.get(Endpoints.MiddlemanCustomerSales.getById(id));
    const data = res.data?.data ?? res.data;
    return data ? mapMiddlemanCustomerSaleDto(data) : null;
  } catch (err) {
    console.warn('fetchMiddlemanCustomerSaleByIdApi fallback:', err?.message || err);
    return null;
  }
}

export async function deleteMiddlemanCustomerApi(id) {
  if (!id) return false;
  await api.delete(Endpoints.MiddlemanCustomers.delete(id));
  return true;
}

export async function fetchMiddlemanCustomerHistoryApi(id) {
  if (!id) return null;
  try {
    const res = await api.get(Endpoints.MiddlemanCustomers.history(id));
    return res.data?.data ?? res.data ?? null;
  } catch (err) {
    console.warn('fetchMiddlemanCustomerHistoryApi error:', err?.message || err);
    return null;
  }
}

function buildCustomerSaleRequestBody(saleData = {}, isDraft = false) {
  return {
    customerId: saleData.customerId || null,
    customerName: saleData.customerName || 'Direct Customer',
    mobile: saleData.mobile || null,
    cropName: saleData.cropName || '',
    variety: saleData.variety || 'Standard',
    qualityGrade: saleData.qualityGrade || saleData.quality || 'Grade A',
    quantity: Number(saleData.quantity) || 0,
    unit: saleData.unit || 'Quintal',
    rate: Number(saleData.rate || saleData.price) || 0,
    subtotal: Number(saleData.subtotal) || 0,
    deliveryCharges: Number(saleData.deliveryCharges) || 0,
    deliveryAddress: saleData.deliveryAddress || null,
    finalAmount: Number(saleData.finalAmount) || 0,
    salesDate: saleData.salesDate ? new Date(saleData.salesDate).toISOString() : new Date().toISOString(),
    expectedPaymentDate: saleData.expectedPaymentDate ? new Date(saleData.expectedPaymentDate).toISOString() : null,
    expectedDeliveryDate: saleData.expectedDeliveryDate ? new Date(saleData.expectedDeliveryDate).toISOString() : null,
    isDraft: Boolean(isDraft),
    notes: saleData.notes || null,
  };
}

export async function createMiddlemanCustomerSaleApi(saleData, isDraft = false) {
  try {
    const res = await api.post(Endpoints.MiddlemanCustomerSales.create, buildCustomerSaleRequestBody(saleData, isDraft));
    const data = res.data?.data;
    return data ? mapMiddlemanCustomerSaleDto(data) : null;
  } catch (err) {
    console.error('createMiddlemanCustomerSaleApi error:', err);
    throw err;
  }
}

export async function updateMiddlemanCustomerSaleApi(id, saleData, isDraft = false) {
  if (!id) return null;
  try {
    const res = await api.put(Endpoints.MiddlemanCustomerSales.update(id), buildCustomerSaleRequestBody(saleData, isDraft));
    const data = res.data?.data;
    return data ? mapMiddlemanCustomerSaleDto(data) : null;
  } catch (err) {
    console.error('updateMiddlemanCustomerSaleApi error:', err);
    throw err;
  }
}

export async function deleteMiddlemanCustomerSaleApi(id) {
  if (!id) return false;
  await api.delete(Endpoints.MiddlemanCustomerSales.delete(id));
  return true;
}
