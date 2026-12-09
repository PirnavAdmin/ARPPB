/**
 * AgriConnect ERP - Authentication & Role-Access Service Layer
 * Connected to backend Authentication, Registration, and RoleAccess APIs
 * via src/API/Config.js and src/API/Endpoints.js.
 */

import api, { saveAuthTokens, getStoredRefreshToken } from '../../API/Config';
import Endpoints from '../../API/Endpoints';
import {
  DUPLICATE_MOBILE_MESSAGE,
  isDuplicateMobileMessage,
  extractBackendDemoOtp,
} from './otpService';

/**
 * Maps frontend role labels ('Farmer', 'Customer', 'Middle Man', 'Vendor')
 * to the backend UserRole enum ('Farmer', 'Customer', 'Middleman', 'Vendor').
 */
export const mapRoleToBackend = (role) => {
  if (!role) return '';
  const cleaned = String(role)
    .trim()
    .toLowerCase()
    .replace(/[\s_-]+/g, '');
  if (cleaned === 'farmer' || cleaned === '1') return 'Farmer';
  if (cleaned === 'customer' || cleaned === '2') return 'Customer';
  if (cleaned === 'middleman' || cleaned === 'supplier' || cleaned === '3') {
    return 'Middleman';
  }
  if (cleaned === 'vendor' || cleaned === '4') return 'Vendor';
  return String(role).trim();
};

/**
 * Normalizes Axios / ASP.NET Core / FluentValidation / ApiResponse errors into a structured Error
 */
const parseAuthApiError = (error, fallbackMessage) => {
  if (error?.isNormalizedAuthError) {
    return error;
  }

  const response = error?.response;
  const status = response?.status || error?.status;
  const data = response?.data || error?.data;

  let message = fallbackMessage;
  const fieldErrors = {};
  const rawErrors = [];

  if (data && typeof data === 'object') {
    if (Array.isArray(data.errors) && data.errors.length > 0) {
      rawErrors.push(...data.errors);
      message = data.errors[0] || data.message || fallbackMessage;
    } else if (data.errors && typeof data.errors === 'object') {
      Object.entries(data.errors).forEach(([fieldKey, val]) => {
        const errMsg = Array.isArray(val) ? val[0] : String(val);
        if (!errMsg) return;
        rawErrors.push(errMsg);
        const lowerKey = fieldKey.toLowerCase();
        if (lowerKey.includes('fullname') || lowerKey.includes('name')) {
          fieldErrors.fullName = errMsg;
        } else if (lowerKey.includes('mobile') || lowerKey.includes('phone')) {
          fieldErrors.phone = errMsg;
          fieldErrors.contactNumber = errMsg;
        } else if (lowerKey.includes('identifier')) {
          fieldErrors.contactNumber = errMsg;
        } else if (lowerKey.includes('email')) {
          fieldErrors.email = errMsg;
        } else if (lowerKey.includes('role')) {
          fieldErrors.role = errMsg;
        } else if (lowerKey.includes('confirm')) {
          fieldErrors.confirmPassword = errMsg;
        } else if (lowerKey.includes('password')) {
          fieldErrors.password = errMsg;
          fieldErrors.newPassword = errMsg;
        }
      });
      const firstFieldErr = Object.values(fieldErrors)[0];
      message = firstFieldErr || data.message || data.title || fallbackMessage;
    } else if (data.message || data.title || data.error) {
      const rawMsg = String(data.message || data.title || data.error).trim();
      if (/retrying automatically/i.test(rawMsg)) {
        message =
          'The authentication server is temporarily unreachable after retrying. Please verify the backend API is running and try again.';
      } else {
        message = rawMsg;
      }
    }
  } else if (typeof data === 'string' && data.trim()) {
    const trimmed = data.trim();
    if (trimmed.startsWith('<!DOCTYPE') || trimmed.toLowerCase().startsWith('<html')) {
      message =
        'Received an unexpected HTML response instead of JSON from the API server. Verify VITE_API_BASE_URL.';
    } else {
      message = trimmed;
    }
  } else if (error?.code === 'ECONNABORTED') {
    message =
      'The authentication request timed out. Please check your network connection and try again.';
  } else if (!response && error?.request) {
    message =
      'Unable to reach the authentication server. Please verify the backend API is running.';
  } else if (error?.message) {
    message = error.message;
  }

  const duplicateMobile = isDuplicateMobileMessage(status, message, rawErrors);
  if (duplicateMobile) {
    message = DUPLICATE_MOBILE_MESSAGE;
    fieldErrors.phone = DUPLICATE_MOBILE_MESSAGE;
  } else if (
    message.toLowerCase().includes('email') &&
    message.toLowerCase().includes('already registered')
  ) {
    fieldErrors.email = message;
  }

  const normalizedError = new Error(message);
  normalizedError.status = status;
  normalizedError.data = data;
  normalizedError.fieldErrors = fieldErrors;
  normalizedError.isDuplicateMobile = duplicateMobile;
  normalizedError.isNormalizedAuthError = true;
  return normalizedError;
};

/**
 * Register a new user
 * Endpoint: POST /api/v1/Registration
 * @param {Object} data - { fullName, role, email, phone, mobile, password, confirmPassword }
 */
export const register = async ({
  fullName,
  role,
  email,
  phone,
  mobile,
  password,
  confirmPassword,
}) => {
  const cleanMobile = String(mobile || phone || '').replace(/\D/g, '');
  const backendRole = mapRoleToBackend(role);

  const payload = {
    fullName: String(fullName || '').trim(),
    email: email && String(email).trim() ? String(email).trim().toLowerCase() : null,
    mobile: cleanMobile,
    role: backendRole,
    password,
    confirmPassword: confirmPassword ?? password,
  };

  try {
    const response = await api.post(Endpoints.Registration.register, payload);
    const body = response.data;

    if (body && body.success === false) {
      const duplicate = isDuplicateMobileMessage(
        response.status,
        body.message,
        body.errors
      );
      const err = new Error(
        duplicate ? DUPLICATE_MOBILE_MESSAGE : body.message || 'Registration failed.'
      );
      err.status = response.status;
      err.data = body;
      err.isDuplicateMobile = duplicate;
      err.fieldErrors = duplicate ? { phone: DUPLICATE_MOBILE_MESSAGE } : {};
      err.isNormalizedAuthError = true;
      throw err;
    }

    const userData = body?.data || body?.user || {};
    const normalizedUser = {
      userId: userData.userId ?? userData.id ?? null,
      fullName: userData.fullName || payload.fullName,
      email: userData.email ?? payload.email,
      mobile: userData.mobile || cleanMobile,
      contactNumber: userData.mobile || cleanMobile,
      phone: userData.mobile || cleanMobile,
      role: userData.role || backendRole,
      entityCode: userData.entityCode || null,
      createdAt: userData.createdAt || null,
    };

    return {
      success: true,
      message: body?.message || 'Account created successfully.',
      user: normalizedUser,
      data: normalizedUser,
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(error, 'Registration failed. Please try again.');
  }
};

/**
 * Authenticate an existing user with mobile number (or email) and password
 * Endpoint: POST /api/v1/Auth/login
 * @param {Object} credentials - { contactNumber, identifier, password, rememberMe }
 */
export const normalizeLoginIdentifier = (rawValue) => {
  const raw = String(rawValue || '').trim();
  if (raw.includes('@')) {
    return raw.toLowerCase();
  }
  const digits = raw.replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) {
    return digits.slice(2);
  }
  if (digits.length === 11 && digits.startsWith('0')) {
    return digits.slice(1);
  }
  return digits;
};

export const login = async ({ contactNumber, identifier, password, rememberMe }) => {
  const rawIdentifier = identifier || contactNumber || '';
  const cleanIdentifier = normalizeLoginIdentifier(rawIdentifier);

  const payload = {
    identifier: cleanIdentifier,
    password,
  };

  try {
    const response = await api.post(Endpoints.Auth.login, payload);
    const body = response.data;

    if (!body || typeof body !== 'object') {
      const err = new Error(
        'Unexpected non-JSON response from authentication server. Please verify API configuration.'
      );
      err.status = response.status;
      err.isNormalizedAuthError = true;
      throw err;
    }

    if (body.success === false) {
      const err = new Error(body.message || 'Invalid login credentials.');
      err.status = response.status;
      err.data = body;
      err.isNormalizedAuthError = true;
      throw err;
    }

    const userData = body?.data || body?.user || {};
    const accessToken =
      userData?.accessToken || body?.accessToken || body?.token || null;

    if (!accessToken || typeof accessToken !== 'string') {
      const err = new Error(
        'Authentication server did not return a valid access token. Please try again.'
      );
      err.status = response.status;
      err.data = body;
      err.isNormalizedAuthError = true;
      throw err;
    }
    const tokenType = userData?.tokenType || body?.tokenType || 'Bearer';
    const expiresAt = userData?.expiresAt || body?.expiresAt || null;
    const refreshToken =
      userData?.refreshToken || body?.refreshToken || null;
    const refreshTokenExpiresAt =
      userData?.refreshTokenExpiresAt || body?.refreshTokenExpiresAt || null;

    const normalizedUser = {
      userId: userData.userId ?? userData.id ?? null,
      fullName: userData.fullName || userData.userName || '',
      email: userData.email || null,
      mobile: userData.mobile || userData.contactNumber || cleanIdentifier,
      contactNumber: userData.mobile || userData.contactNumber || cleanIdentifier,
      phone: userData.mobile || userData.contactNumber || cleanIdentifier,
      role: userData.role || body?.role || null,
      entityCode: userData.entityCode || null,
      accessToken,
      tokenType,
      expiresAt,
      refreshToken,
      refreshTokenExpiresAt,
    };

    if (accessToken || refreshToken) {
      saveAuthTokens({
        accessToken,
        refreshToken,
        expiresAt,
        refreshTokenExpiresAt,
        role: normalizedUser.role,
        rememberMe,
      });
    }

    return {
      success: true,
      message: body?.message || 'Login successful.',
      token: accessToken,
      accessToken,
      tokenType,
      expiresAt,
      refreshToken,
      refreshTokenExpiresAt,
      rememberMe: Boolean(rememberMe),
      user: normalizedUser,
      data: normalizedUser,
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(
      error,
      'Invalid login credentials. Please verify your contact number and password.'
    );
  }
};

/**
 * Step 1: Send OTP for password recovery
 * Endpoint: POST /api/v1/Auth/forgot-password
 * @param {Object} data - { phone, mobile, email }
 */
export const sendForgotPasswordOTP = async ({ phone, mobile, email }) => {
  const cleanMobile = String(mobile || phone || '').replace(/\D/g, '');
  const cleanEmail =
    email && String(email).trim() ? String(email).trim().toLowerCase() : null;

  const payload = cleanEmail ? { email: cleanEmail } : { mobile: cleanMobile };

  try {
    const response = await api.post(Endpoints.Auth.forgotPassword, payload);
    const body = response.data;

    if (body && body.success === false) {
      const err = new Error(body.message || 'Failed to send password reset OTP.');
      err.status = response.status;
      err.data = body;
      err.isNormalizedAuthError = true;
      throw err;
    }

    const { rawDevOtp, demoOtp } = extractBackendDemoOtp(body);

    const statusMessage = demoOtp
      ? body?.data || body?.message || 'OTP generated successfully. It expires in 5 minutes.'
      : 'OTP sent successfully to your registered mobile number.';

    return {
      success: true,
      message: statusMessage,
      demoOtp,
      rawDevOtp,
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(
      error,
      'Failed to send OTP. Please check the number and try again.'
    );
  }
};

/**
 * Step 2: Verify 6-digit password recovery OTP
 * Endpoint: POST /api/v1/Auth/verify-otp
 * @param {Object} data - { phone, mobile, email, otp }
 */
export const verifyForgotPasswordOTP = async ({ phone, mobile, email, otp }) => {
  const cleanMobile = String(mobile || phone || '').replace(/\D/g, '');
  const cleanEmail =
    email && String(email).trim() ? String(email).trim().toLowerCase() : null;
  const cleanOtp = String(otp || '')
    .trim()
    .replace(/^DEV-/i, '')
    .replace(/\D/g, '');

  const payload = cleanEmail
    ? { email: cleanEmail, otp: cleanOtp }
    : { mobile: cleanMobile, otp: cleanOtp };

  try {
    const response = await api.post(Endpoints.Auth.verifyOtp, payload);
    const body = response.data;

    if (body && body.success === false) {
      const err = new Error(body.message || 'Invalid or expired OTP code.');
      err.status = response.status;
      err.data = body;
      err.isNormalizedAuthError = true;
      throw err;
    }

    return {
      success: true,
      verified: true,
      message:
        (typeof body?.data === 'string' && body.data) ||
        body?.message ||
        'OTP verified successfully.',
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(
      error,
      'Invalid or expired OTP code. Please try again.'
    );
  }
};

/**
 * Step 3: Reset password after OTP verification
 * Endpoint: POST /api/v1/Auth/reset-password
 * @param {Object} data - { phone, mobile, email, newPassword, confirmPassword }
 */
export const resetPassword = async ({
  phone,
  mobile,
  email,
  newPassword,
  confirmPassword,
}) => {
  const cleanMobile = String(mobile || phone || '').replace(/\D/g, '');
  const cleanEmail =
    email && String(email).trim() ? String(email).trim().toLowerCase() : null;

  const payload = {
    ...(cleanEmail ? { email: cleanEmail } : { mobile: cleanMobile }),
    newPassword,
    confirmPassword: confirmPassword ?? newPassword,
  };

  try {
    const response = await api.post(Endpoints.Auth.resetPassword, payload);
    const body = response.data;

    if (body && body.success === false) {
      const err = new Error(body.message || 'Failed to reset password.');
      err.status = response.status;
      err.data = body;
      err.isNormalizedAuthError = true;
      throw err;
    }

    return {
      success: true,
      message: body?.message || 'Password reset successfully.',
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(
      error,
      'Failed to reset password. Please try again.'
    );
  }
};

/**
 * Verify current JWT token & retrieve authenticated user profile
 * Endpoint: GET /api/v1/role-access/profile
 */
export const fetchAuthenticatedProfile = async () => {
  try {
    const response = await api.get(Endpoints.RoleAccess.profile);
    const body = response.data;
    return {
      success: Boolean(body?.success ?? true),
      userId: body?.userId ?? null,
      fullName: body?.userName || body?.fullName || '',
      mobile: body?.mobile || '',
      email: body?.email ?? null,
      role: body?.role || null,
      message: body?.message || 'Authenticated user access granted.',
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(error, 'Unable to verify authenticated session.');
  }
};

/**
 * Verify role-specific portal authorization with the backend
 * Endpoints:
 * - GET /api/v1/role-access/farmer
 * - GET /api/v1/role-access/customer
 * - GET /api/v1/role-access/middleman
 * - GET /api/v1/role-access/vendor
 */
export const verifyRoleAccess = async (role) => {
  const normalized = String(role || '')
    .trim()
    .toLowerCase()
    .replace(/[\s_-]+/g, '');

  const roleEndpointMap = {
    farmer: Endpoints.RoleAccess.farmer,
    customer: Endpoints.RoleAccess.customer,
    middleman: Endpoints.RoleAccess.middleman,
    supplier: Endpoints.RoleAccess.middleman,
    vendor: Endpoints.RoleAccess.vendor,
  };

  const targetEndpoint = roleEndpointMap[normalized];
  if (!targetEndpoint) {
    const err = new Error(`Unrecognized portal role: ${role}`);
    err.status = 403;
    throw err;
  }

  try {
    const response = await api.get(targetEndpoint);
    const body = response.data;
    return {
      success: Boolean(body?.success ?? true),
      role: body?.role || role,
      userId: body?.userId ?? null,
      userName: body?.userName || '',
      message: body?.message || 'Role access granted.',
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(error, 'Access denied for this portal role.');
  }
};

/**
 * Verify business access authorization with the backend
 * Endpoint: GET /api/v1/role-access/business-access
 */
export const verifyBusinessAccess = async () => {
  try {
    const response = await api.get(Endpoints.RoleAccess.businessAccess);
    const body = response.data;
    return {
      success: Boolean(body?.success ?? true),
      userId: body?.userId ?? null,
      role: body?.role || null,
      message: body?.message || 'Business access granted.',
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(error, 'Business access denied.');
  }
};

/**
 * Rotate a refresh token and issue a fresh JWT access token
 * Endpoint: POST /api/v1/Auth/refresh
 */
export const refreshSession = async (explicitRefreshToken = null) => {
  const tokenToUse = explicitRefreshToken || getStoredRefreshToken();
  if (!tokenToUse) {
    throw parseAuthApiError(new Error('No refresh token available.'), 'Session expired. Please sign in again.');
  }

  try {
    const response = await api.post(Endpoints.Auth.refresh, {
      refreshToken: tokenToUse,
    });
    const body = response.data;
    const data = body?.data || body || {};

    if (body && body.success === false) {
      throw parseAuthApiError({ response, data: body }, body.message || 'Failed to refresh session.');
    }

    const accessToken = data.accessToken || data.token || null;
    const refreshToken = data.refreshToken || tokenToUse;
    const expiresAt = data.expiresAt || null;
    const refreshTokenExpiresAt = data.refreshTokenExpiresAt || null;

    if (accessToken) {
      saveAuthTokens({
        accessToken,
        refreshToken,
        expiresAt,
        refreshTokenExpiresAt,
        role: data.role || null,
      });
    }

    return {
      success: true,
      accessToken,
      token: accessToken,
      tokenType: data.tokenType || 'Bearer',
      expiresAt,
      refreshToken,
      refreshTokenExpiresAt,
      user: {
        userId: data.userId ?? null,
        fullName: data.fullName || '',
        email: data.email ?? null,
        mobile: data.mobile || '',
        role: data.role || null,
      },
      raw: body,
    };
  } catch (error) {
    throw parseAuthApiError(error, 'Refresh token is invalid, expired, or revoked.');
  }
};

/**
 * Revoke the active refresh token on the backend
 * Endpoint: POST /api/v1/Auth/logout
 */
export const logoutSession = async (explicitRefreshToken = null) => {
  const tokenToRevoke = explicitRefreshToken || getStoredRefreshToken();
  if (!tokenToRevoke) {
    return { success: true };
  }

  try {
    await api.post(Endpoints.Auth.logout, {
      refreshToken: tokenToRevoke,
    });
    return { success: true };
  } catch {
    // Non-blocking: local logout should always succeed even if the token is already revoked or offline
    return { success: false };
  }
};

export default {
  register,
  login,
  refreshSession,
  logoutSession,
  sendForgotPasswordOTP,
  verifyForgotPasswordOTP,
  resetPassword,
  fetchAuthenticatedProfile,
  verifyRoleAccess,
  verifyBusinessAccess,
  mapRoleToBackend,
};

