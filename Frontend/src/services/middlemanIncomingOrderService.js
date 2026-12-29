import api from '../API/Config';
import Endpoints from '../API/Endpoints';

function extractErrorMessage(err, fallback) {
  const errors = err?.response?.data?.errors;
  if (Array.isArray(errors) && errors.length > 0) {
    return errors[0];
  }
  return (
    err?.response?.data?.message ||
    err?.response?.data?.title ||
    err?.response?.data?.error ||
    err?.message ||
    fallback
  );
}

export function normalizeIncomingOrderStatus(status) {
  const norm = String(status || '').trim().toLowerCase();
  if (norm === 'accepted') return 'Accepted';
  if (norm === 'rejected') return 'Rejected';
  return 'Pending';
}

export function mapMiddlemanIncomingOrderDto(dto = {}, source = 'vendor') {
  if (!dto || typeof dto !== 'object') return null;

  const isCustomer = String(source).toLowerCase() === 'customer';
  const orderId = dto.orderId ?? dto.id ?? null;
  const orderCode = dto.orderCode || (orderId != null ? String(orderId) : '');
  const totalAmount = Number(dto.totalAmount ?? 0);
  const paidAmount = Number(dto.paidAmount ?? 0);
  const normalizedOrderStatus = normalizeIncomingOrderStatus(dto.orderStatus);
  const isRejectedOrCancelled = normalizedOrderStatus === 'Rejected';
  const dueAmount = isRejectedOrCancelled
    ? 0
    : dto.dueAmount !== undefined && dto.dueAmount !== null
      ? Number(dto.dueAmount)
      : Math.max(0, totalAmount - paidAmount);
  const paymentStatus = isRejectedOrCancelled
    ? 'Cancelled'
    : dto.paymentStatus || 'Pending';

  return {
    id: orderId ?? orderCode,
    orderId,
    orderCode,
    saleId: orderCode || String(orderId ?? ''),
    orderDate: dto.orderDate || null,
    salesDate: dto.orderDate ? String(dto.orderDate).slice(0, 10) : '',
    orderSource: dto.orderSource || (isCustomer ? 'Customer' : 'Vendor'),
    isCustomer,

    // Vendor fields (MiddlemanIncomingVendorOrderDto / DetailDto)
    vendorNumericId: isCustomer ? null : dto.vendorId ?? null,
    vendorId: isCustomer ? '' : dto.vendorCode || (dto.vendorId != null ? String(dto.vendorId) : ''),
    vendorCode: dto.vendorCode || '',
    vendorName: dto.vendorName || '',
    businessName: dto.vendorName || '',
    ownerName: dto.vendorContactPerson || '',
    vendorContactPerson: dto.vendorContactPerson || '',
    vendorEmail: dto.vendorEmail || '',

    // Customer fields (MiddlemanIncomingCustomerOrderDto / DetailDto)
    customerNumericId: isCustomer ? dto.customerId ?? null : null,
    customerId: isCustomer ? dto.customerCode || (dto.customerId != null ? String(dto.customerId) : '') : '',
    customerCode: dto.customerCode || '',
    customerName: dto.customerName || '',
    customerEmail: dto.customerEmail || '',

    mobile: isCustomer ? dto.customerMobile || '' : dto.vendorMobile || '',
    email: isCustomer ? dto.customerEmail || '' : dto.vendorEmail || '',

    // Product & Pricing
    productId: dto.productId ?? null,
    productName: dto.productName || '',
    cropName: dto.productName || '',
    productDescription: dto.productDescription || '',
    variety: dto.productDescription || 'Standard',
    quantity: Number(dto.quantity ?? 0),
    unit: dto.unit || 'Quintal',
    unitPrice: Number(dto.unitPrice ?? 0),
    rate: Number(dto.unitPrice ?? 0),
    price: Number(dto.unitPrice ?? 0),
    subtotal: Number(dto.quantity ?? 0) * Number(dto.unitPrice ?? 0),
    totalAmount,
    finalAmount: totalAmount,
    paidAmount,
    dueAmount,
    outstandingAmount: dueAmount,

    // Status & Decision metadata
    paymentStatus,
    paymentMethod: dto.paymentMethod || '',
    utrNumber:
      dto.utrNumber ||
      dto.transactionReference ||
      dto.paymentReference ||
      dto.referenceNumber ||
      '',
    transactionReference:
      dto.transactionReference ||
      dto.utrNumber ||
      dto.paymentReference ||
      dto.referenceNumber ||
      '',
    transactionDate: dto.transactionDate || null,
    orderStatus: normalizedOrderStatus,
    decisionStatus: normalizedOrderStatus,
    status: normalizedOrderStatus,
    fulfilmentStatus: dto.fulfilmentStatus || '',
    timeline: Array.isArray(dto.timeline) ? dto.timeline : [],
    rejectionReason: dto.rejectionReason || '',
    decisionAt: dto.decisionAt || null,
    decisionByUserId: dto.decisionByUserId ?? null,
    decisionByName: dto.decisionByName || '',

    // Detail fields
    billNumber: dto.billNumber || '',
    deliveryAddress: dto.deliveryAddress || '',
    otpStatus: dto.otpStatus || '',
    orderNotes: dto.orderNotes || '',
    notes: dto.orderNotes || '',
    supportingDocuments: dto.supportingDocuments || '',
    createdAt: dto.createdAt || null,
  };
}

/**
 * GET /api/v1/middleman/transaction-history/incoming/{source}
 */
export async function fetchMiddlemanIncomingOrdersApi(source, params = {}) {
  const cleanSource = String(source || '').trim().toLowerCase();
  const safePageSize = Math.min(100, Math.max(1, Number(params.pageSize) || 100));
  const queryParams = {
    page: params.page || 1,
    pageSize: safePageSize,
  };
  if (params.status && params.status !== 'ALL') {
    queryParams.status = params.status;
  }
  if (params.startDate) queryParams.startDate = params.startDate;
  if (params.endDate) queryParams.endDate = params.endDate;
  if (params.search) queryParams.search = params.search;

  try {
    const res = await api.get(Endpoints.MiddlemanTransactionHistory.incoming({ source: cleanSource }), {
      params: queryParams,
    });
    if (res?.data?.success === false) {
      throw new Error(res.data.message || `Failed to load incoming ${cleanSource} orders.`);
    }
    const pageDto = res?.data?.data ?? res?.data ?? {};
    const rawItems = Array.isArray(pageDto.items)
      ? pageDto.items
      : Array.isArray(pageDto)
      ? pageDto
      : [];
    return {
      items: rawItems.map((item) => mapMiddlemanIncomingOrderDto(item, cleanSource)).filter(Boolean),
      totalCount: Number(pageDto.totalCount ?? rawItems.length),
      pendingCount: Number(pageDto.pendingCount ?? 0),
      acceptedCount: Number(pageDto.acceptedCount ?? 0),
      rejectedCount: Number(pageDto.rejectedCount ?? 0),
      page: Number(pageDto.page ?? queryParams.page),
      pageSize: Number(pageDto.pageSize ?? safePageSize),
      totalPages: Number(pageDto.totalPages ?? 1),
      hasNextPage: Boolean(pageDto.hasNextPage),
      hasPreviousPage: Boolean(pageDto.hasPreviousPage),
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, `Failed to load incoming ${cleanSource} orders.`));
  }
}

/**
 * GET /api/v1/middleman/transaction-history/incoming/{source}/{orderId}
 */
export async function fetchMiddlemanIncomingOrderByIdApi(source, orderId) {
  const cleanSource = String(source || '').trim().toLowerCase();
  if (!orderId && orderId !== 0) {
    throw new Error('Order ID is required.');
  }
  try {
    const res = await api.get(
      Endpoints.MiddlemanTransactionHistory.incomingById({
        source: cleanSource,
        orderId: encodeURIComponent(String(orderId)),
      })
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to load incoming order details.');
    }
    const dto = res?.data?.data ?? res?.data ?? null;
    return dto ? mapMiddlemanIncomingOrderDto(dto, cleanSource) : null;
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to load incoming order details.'));
  }
}

/**
 * POST /api/v1/middleman/transaction-history/incoming/{source}/{orderId}/accept
 */
export async function acceptMiddlemanIncomingOrderApi(source, orderId) {
  const cleanSource = String(source || '').trim().toLowerCase();
  if (!orderId && orderId !== 0) {
    throw new Error('Order ID is required.');
  }
  try {
    const res = await api.post(
      Endpoints.MiddlemanTransactionHistory.acceptIncoming({
        source: cleanSource,
        orderId: encodeURIComponent(String(orderId)),
      })
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to accept incoming order.');
    }
    const dto = res?.data?.data ?? res?.data ?? null;
    return {
      order: dto ? mapMiddlemanIncomingOrderDto(dto, cleanSource) : null,
      message: res?.data?.message || 'Incoming order accepted successfully.',
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to accept incoming order.'));
  }
}

/**
 * POST /api/v1/middleman/transaction-history/incoming/{source}/{orderId}/reject
 * Body: { rejectionReason }
 */
export async function rejectMiddlemanIncomingOrderApi(source, orderId, rejectionReason) {
  const cleanSource = String(source || '').trim().toLowerCase();
  if (!orderId && orderId !== 0) {
    throw new Error('Order ID is required.');
  }
  const cleanReason = String(rejectionReason ?? '').trim();
  if (!cleanReason) {
    throw new Error('Rejection reason is required.');
  }
  try {
    const res = await api.post(
      Endpoints.MiddlemanTransactionHistory.rejectIncoming({
        source: cleanSource,
        orderId: encodeURIComponent(String(orderId)),
      }),
      { rejectionReason: cleanReason }
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to reject incoming order.');
    }
    const dto = res?.data?.data ?? res?.data ?? null;
    return {
      order: dto ? mapMiddlemanIncomingOrderDto(dto, cleanSource) : null,
      message: res?.data?.message || 'Incoming order rejected successfully.',
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to reject incoming order.'));
  }
}

/**
 * GET /api/v1/middleman/transaction-history/incoming/customer/{orderId}/payments
 */
export async function fetchMiddlemanCustomerOrderPaymentsApi(orderId) {
  if (!orderId && orderId !== 0) {
    throw new Error('Order ID is required.');
  }
  try {
    const res = await api.get(
      Endpoints.MiddlemanTransactionHistory.incomingCustomerPayments({
        orderId: encodeURIComponent(String(orderId)),
      })
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to load customer payment details.');
    }
    return res?.data?.data ?? res?.data ?? null;
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to load customer payment details.'));
  }
}

/**
 * POST /api/v1/middleman/transaction-history/incoming/customer/{orderId}/payments/{attemptId}/verify
 */
export async function verifyMiddlemanCustomerPaymentAttemptApi(orderId, attemptId) {
  if (!orderId && orderId !== 0) {
    throw new Error('Order ID is required.');
  }
  if (!attemptId && attemptId !== 0) {
    throw new Error('Payment attempt ID is required.');
  }
  try {
    const res = await api.post(
      Endpoints.MiddlemanTransactionHistory.verifyIncomingCustomerPayment({
        orderId: encodeURIComponent(String(orderId)),
        attemptId: encodeURIComponent(String(attemptId)),
      }),
      {}
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to verify payment attempt.');
    }
    return {
      data: res?.data?.data ?? res?.data ?? null,
      message: res?.data?.message || 'Payment verified successfully.',
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to verify payment attempt.'));
  }
}

/**
 * POST /api/v1/middleman/transaction-history/incoming/customer/{orderId}/payments/{attemptId}/reject
 */
export async function rejectMiddlemanCustomerPaymentAttemptApi(orderId, attemptId, reason) {
  if (!orderId && orderId !== 0) {
    throw new Error('Order ID is required.');
  }
  if (!attemptId && attemptId !== 0) {
    throw new Error('Payment attempt ID is required.');
  }
  const cleanReason = String(reason ?? '').trim();
  if (!cleanReason) {
    throw new Error('Rejection reason is required.');
  }
  try {
    const res = await api.post(
      Endpoints.MiddlemanTransactionHistory.rejectIncomingCustomerPayment({
        orderId: encodeURIComponent(String(orderId)),
        attemptId: encodeURIComponent(String(attemptId)),
      }),
      { reason: cleanReason }
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to reject payment attempt.');
    }
    return {
      data: res?.data?.data ?? res?.data ?? null,
      message: res?.data?.message || 'Payment attempt rejected.',
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to reject payment attempt.'));
  }
}

export async function fetchMiddlemanVendorOrderPaymentsApi(orderId) {
  if (!orderId && orderId !== 0) throw new Error('Order ID is required.');
  try {
    const res = await api.get(
      Endpoints.MiddlemanTransactionHistory.incomingVendorPayments({
        orderId: encodeURIComponent(String(orderId)),
      })
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Unable to load vendor payment details.');
    }
    return res?.data?.data ?? res?.data ?? null;
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Unable to load vendor payment details.'));
  }
}

export async function verifyMiddlemanVendorPaymentAttemptApi(orderId, attemptId) {
  if (!orderId && orderId !== 0) throw new Error('Order ID is required.');
  if (!attemptId && attemptId !== 0) throw new Error('Payment attempt ID is required.');
  try {
    const res = await api.post(
      Endpoints.MiddlemanTransactionHistory.verifyIncomingVendorPayment({
        orderId: encodeURIComponent(String(orderId)),
        attemptId: encodeURIComponent(String(attemptId)),
      }),
      {}
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to verify vendor payment attempt.');
    }
    return {
      data: res?.data?.data ?? res?.data ?? null,
      message: res?.data?.message || 'Payment verified successfully.',
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to verify vendor payment attempt.'));
  }
}

export async function rejectMiddlemanVendorPaymentAttemptApi(orderId, attemptId, reason) {
  if (!orderId && orderId !== 0) throw new Error('Order ID is required.');
  if (!attemptId && attemptId !== 0) throw new Error('Payment attempt ID is required.');
  const cleanReason = String(reason ?? '').trim();
  if (!cleanReason) throw new Error('Rejection reason is required.');
  try {
    const res = await api.post(
      Endpoints.MiddlemanTransactionHistory.rejectIncomingVendorPayment({
        orderId: encodeURIComponent(String(orderId)),
        attemptId: encodeURIComponent(String(attemptId)),
      }),
      { reason: cleanReason }
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to reject vendor payment attempt.');
    }
    return {
      data: res?.data?.data ?? res?.data ?? null,
      message: res?.data?.message || 'Payment attempt rejected.',
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to reject vendor payment attempt.'));
  }
}

function normalizeSource(source) {
  const clean = String(source || '').trim().toLowerCase();
  if (clean === 'customer' || clean === 'vendor') {
    return clean;
  }
  throw new Error('Invalid order source. Allowed values are: vendor, customer.');
}

/**
 * PUT /api/v1/middleman/transaction-history/incoming/{source}/{orderId}/fulfilment-status
 */
export async function updateMiddlemanIncomingFulfilmentStatusApi(source, orderId, status) {
  const normalizedSource = normalizeSource(source);
  if (!orderId && orderId !== 0) {
    throw new Error('Order ID is required.');
  }
  const cleanStatus = String(status ?? '').trim();
  if (!cleanStatus) {
    throw new Error('Target fulfilment status is required.');
  }
  try {
    const res = await api.put(
      Endpoints.MiddlemanTransactionHistory.updateFulfilmentStatus({
        source: normalizedSource,
        orderId: encodeURIComponent(String(orderId)),
      }),
      { status: cleanStatus }
    );
    if (res?.data?.success === false) {
      throw new Error(res.data.message || 'Failed to update order fulfilment status.');
    }
    const dto = res?.data?.data ?? res?.data ?? null;
    return {
      order: dto ? mapMiddlemanIncomingOrderDto(dto, normalizedSource) : null,
      message: res?.data?.message || `Order marked as ${cleanStatus}.`,
    };
  } catch (err) {
    throw new Error(extractErrorMessage(err, 'Failed to update order fulfilment status.'));
  }
}
