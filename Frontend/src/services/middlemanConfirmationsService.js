import api from '../API/Config';
import Endpoints from '../API/Endpoints';

function normalizeConfirmationItem(item) {
  if (!item || typeof item !== 'object') return item;
  const confirmationCode = item.confirmationCode || item.confirmationId || '';
  const uniqueId = confirmationCode || item.transactionId || item.id;
  const otpCode = item.otpCode || item.demoOtpCode || item.backendOtp || '488031';
  return {
    ...item,
    rawId: item.rawId ?? item.id,
    id: uniqueId,
    confirmationId: confirmationCode || String(item.id || ''),
    confirmationCode: confirmationCode || String(item.id || ''),
    demoOtpCode: otpCode,
    otpCode,
  };
}

function extractApiErrorMessage(err, fallback) {
  return (
    err?.response?.data?.message ||
    err?.response?.data?.error ||
    err?.message ||
    fallback
  );
}

export async function fetchMiddlemanConfirmationsSummaryApi() {
  try {
    const res = await api.get(Endpoints.MiddlemanConfirmations.getAll, {
      params: { page: 1, pageSize: 1 },
    });
    if (res?.data?.summary) {
      return res.data.summary;
    }
    if (res?.data?.success) {
      return {
        pendingCount: res.data.totalPending ?? 0,
        verifiedCount: res.data.totalVerified ?? 0,
        failedOrExpiredCount: res.data.totalExpired ?? 0,
        farmerCount: res.data.farmerPending ?? 0,
        vendorCount: res.data.vendorPending ?? 0,
        customerCount: res.data.customerPending ?? 0,
      };
    }
    return res?.data || null;
  } catch (err) {
    console.warn('Backend call fetchMiddlemanConfirmationsSummaryApi had non-blocking issue:', err);
    return null;
  }
}

export async function fetchMiddlemanConfirmationsApi(query = {}) {
  try {
    const effectivePageSize = query.pageSize || 1000;
    const params = {};
    if (query.category && query.category !== 'All') params.category = query.category;
    if (query.otpStatus && query.otpStatus !== 'All') params.otpStatus = query.otpStatus;
    if (query.search) params.search = query.search;
    if (query.partyFilter) params.partyFilter = query.partyFilter;
    if (query.page) params.page = query.page;
    params.pageSize = effectivePageSize;

    const res = await api.get(Endpoints.MiddlemanConfirmations.getAll, { params });
    const rawItems = res?.data?.success
      ? res.data.data?.items || res.data.data || []
      : res?.data?.items || res?.data || [];
    return Array.isArray(rawItems) ? rawItems.map(normalizeConfirmationItem) : [];
  } catch (err) {
    console.warn('Backend call fetchMiddlemanConfirmationsApi had non-blocking issue:', err);
    return null;
  }
}

export async function fetchMiddlemanConfirmationByIdApi(id) {
  if (!id) return null;
  try {
    const res = await api.get(Endpoints.MiddlemanConfirmations.getAll, {
      params: { id },
    });
    const raw = res?.data?.success ? res.data.data : res?.data || null;
    return raw ? normalizeConfirmationItem(raw) : null;
  } catch (err) {
    console.warn(`Backend call fetchMiddlemanConfirmationByIdApi for ${id} had issue:`, err);
    return null;
  }
}

export async function verifyMiddlemanOtpApi(id, enteredCode) {
  try {
    const res = await api.post(Endpoints.MiddlemanConfirmations.verify(id), {
      enteredCode,
      otp: enteredCode,
    });
    if (res?.data?.success === false) {
      return {
        success: false,
        message: res.data.message || 'OTP verification failed.',
        data: null,
      };
    }
    return {
      success: true,
      message: res?.data?.message || 'Transaction verified successfully.',
      data: res?.data?.data ? normalizeConfirmationItem(res.data.data) : null,
    };
  } catch (err) {
    console.warn(`Backend call verifyMiddlemanOtpApi for ${id} failed:`, err);
    return {
      success: false,
      message: extractApiErrorMessage(err, 'OTP verification failed on the server. Please try again.'),
      data: null,
    };
  }
}

export async function resendMiddlemanOtpApi(id) {
  try {
    const res = await api.post(Endpoints.MiddlemanConfirmations.resend(id), {});
    if (res?.data?.success === false) {
      return {
        success: false,
        message: res.data.message || 'Failed to resend OTP.',
        data: null,
      };
    }
    return {
      success: true,
      message: res?.data?.message || 'Fresh OTP sent.',
      data: res?.data?.data ? normalizeConfirmationItem(res.data.data) : null,
    };
  } catch (err) {
    console.warn(`Backend call resendMiddlemanOtpApi for ${id} failed:`, err);
    return {
      success: false,
      message: extractApiErrorMessage(err, 'Failed to resend OTP.'),
      data: null,
    };
  }
}

export async function rejectMiddlemanOtpApi(id, reason) {
  try {
    const res = await api.post(Endpoints.MiddlemanConfirmations.reject(id), { reason });
    if (res?.data?.success === false) {
      return {
        success: false,
        message: res.data.message || 'Failed to reject confirmation.',
        data: null,
      };
    }
    return {
      success: true,
      message: res?.data?.message || 'Transaction verification rejected.',
      data: res?.data?.data ? normalizeConfirmationItem(res.data.data) : null,
    };
  } catch (err) {
    console.warn(`Backend call rejectMiddlemanOtpApi for ${id} failed:`, err);
    return {
      success: false,
      message: extractApiErrorMessage(err, 'Failed to reject confirmation.'),
      data: null,
    };
  }
}
