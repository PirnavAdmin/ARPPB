import { createContext, useState, useCallback, useMemo, useEffect } from 'react';
import { INITIAL_VENDOR_PROFILE } from '../data/mockNotifications';
import { STORAGE_KEYS } from '../utils/constants';
import { readStorage, writeStorage } from '../services/api';
import {
  AUTH_SESSION_STORAGE_KEY,
  AUTH_TOKEN_STORAGE_KEY,
  AUTH_REFRESH_TOKEN_STORAGE_KEY,
  clearAllAuthTokens,
  getStoredRefreshToken,
  parseJwtClaims,
  saveAuthTokens,
  writeAuthSession,
} from '../API/Config';
import {
  fetchAuthenticatedProfile,
  logoutSession,
  refreshSession,
} from '../services/auth/authService';

const VENDOR_ACTIVE_OWNER_KEY = 'arppb_vendor_active_owner_v1';

const VENDOR_SCOPED_STORAGE_KEYS = [
  STORAGE_KEYS.VENDOR_PROFILE,
  STORAGE_KEYS.FARMERS,
  STORAGE_KEYS.MIDDLEMEN,
  STORAGE_KEYS.CUSTOMERS,
  STORAGE_KEYS.PURCHASES,
  STORAGE_KEYS.INVENTORY,
  STORAGE_KEYS.STOCK_MOVEMENTS,
  STORAGE_KEYS.PROCESSING,
  STORAGE_KEYS.PRODUCTS,
  STORAGE_KEYS.PRODUCT_BATCHES,
  STORAGE_KEYS.SALES,
  STORAGE_KEYS.ORDERS,
  STORAGE_KEYS.CONFIRMATIONS,
  STORAGE_KEYS.LEDGER,
  STORAGE_KEYS.NOTIFICATIONS,
];

export function clearVendorScopedStorage() {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return;
    VENDOR_SCOPED_STORAGE_KEYS.forEach((key) => {
      window.localStorage.removeItem(key);
    });
  } catch {
    // Ignore storage errors
  }
}

export function resolveVendorOwnerKey(user, token = null) {
  if (!user && !token) return null;
  const claims = token ? parseJwtClaims(token) : null;
  const uid = user?.userId ?? user?.id ?? claims?.userId ?? null;
  if (uid !== null && uid !== undefined && String(uid).trim() !== '') {
    return `uid:${String(uid).trim()}`;
  }
  const mobile = String(user?.mobile || user?.contactNumber || user?.phone || '').replace(/\D/g, '');
  if (mobile) return `mob:${mobile}`;
  const email = String(user?.email || '').trim().toLowerCase();
  if (email) return `email:${email}`;
  return null;
}

const EMPTY_AUTH_SESSION = {
  isAuthenticated: false,
  token: null,
  refreshToken: null,
  tokenType: 'Bearer',
  expiresAt: null,
  refreshTokenExpiresAt: null,
  user: null,
};

export const PORTAL_HOME_PATHS = {
  vendor: '/vendor/dashboard',
  middleman: '/middleman/dashboard',
  farmer: '/farmer',
  customer: '/customer/dashboard',
};

/**
 * Normalize role strings across Registration ('Farmer', 'Vendor', 'Middle Man', 'Customer'),
 * Backend enums ('Farmer', 'Customer', 'Middleman', 'Supplier', 'Vendor'),
 * and Portal route guards ('vendor', 'middleman', 'farmer', 'customer').
 * Returns null if the role is missing or unrecognized.
 */
export function normalizeRole(rawRole) {
  if (rawRole === null || rawRole === undefined || rawRole === '') return null;
  if (typeof rawRole === 'number') {
    if (rawRole === 1) return 'farmer';
    if (rawRole === 2) return 'customer';
    if (rawRole === 3) return 'middleman';
    if (rawRole === 4) return 'vendor';
    return null;
  }
  const cleaned = String(rawRole)
    .trim()
    .toLowerCase()
    .replace(/[\s_-]+/g, '');
  if (cleaned === 'farmer' || cleaned === '1') return 'farmer';
  if (cleaned === 'customer' || cleaned === '2') return 'customer';
  if (cleaned === 'middleman' || cleaned === 'supplier' || cleaned === '3') {
    return 'middleman';
  }
  if (cleaned === 'vendor' || cleaned === '4') return 'vendor';
  return null;
}

/**
 * Resolve the portal dashboard route for a given backend role.
 * Returns null if the role is missing or unknown.
 */
export function getDashboardPathByRole(rawRole) {
  const normalized = normalizeRole(rawRole);
  return normalized ? PORTAL_HOME_PATHS[normalized] || null : null;
}

function readStoredAuthSession() {
  try {
    const sessionRaw = window.sessionStorage.getItem(AUTH_SESSION_STORAGE_KEY);
    const storage = sessionRaw ? window.sessionStorage : window.localStorage;
    const raw = sessionRaw || storage.getItem(AUTH_SESSION_STORAGE_KEY);
    if (!raw) return EMPTY_AUTH_SESSION;

    const parsed = JSON.parse(raw);
    if (storage === window.localStorage && parsed?.rememberMe !== true) {
      clearAllAuthTokens();
      return EMPTY_AUTH_SESSION;
    }
    if (!parsed || !parsed.isAuthenticated || !parsed.user) {
      return EMPTY_AUTH_SESSION;
    }

    const resolvedRole = normalizeRole(parsed.user.role);
    if (!resolvedRole) {
      return EMPTY_AUTH_SESSION;
    }

    const refreshToken =
      parsed.refreshToken ||
      parsed.user?.refreshToken ||
      storage.getItem(AUTH_REFRESH_TOKEN_STORAGE_KEY) ||
      null;

    if (parsed.expiresAt && !refreshToken) {
      const expiryMs = new Date(parsed.expiresAt).getTime();
      if (!Number.isNaN(expiryMs) && expiryMs <= Date.now()) {
        clearAllAuthTokens();
        return EMPTY_AUTH_SESSION;
      }
    }

    const token =
      parsed.token ||
      parsed.accessToken ||
      parsed.user?.accessToken ||
      storage.getItem(AUTH_TOKEN_STORAGE_KEY) ||
      null;

    return {
      isAuthenticated: true,
      token,
      rememberMe: Boolean(parsed.rememberMe),
      refreshToken,
      tokenType: parsed.tokenType || 'Bearer',
      expiresAt: parsed.expiresAt || null,
      refreshTokenExpiresAt: parsed.refreshTokenExpiresAt || null,
      user: {
        ...parsed.user,
        role: resolvedRole,
      },
    };
  } catch {
    return EMPTY_AUTH_SESSION;
  }
}

export const AuthContext = createContext(null);

const AUTH_CHANNEL_NAME = 'arppb-auth-channel';

export function AuthProvider({ children }) {
  const [authSession, setAuthSession] = useState(() => readStoredAuthSession());
  const [isInitializing, setIsInitializing] = useState(() => {
    const initial = readStoredAuthSession();
    return !initial?.isAuthenticated && typeof window !== 'undefined' && typeof BroadcastChannel !== 'undefined';
  });
  const [authReady, setAuthReady] = useState(() => {
    const initial = readStoredAuthSession();
    return Boolean(initial?.isAuthenticated) || typeof window === 'undefined' || typeof BroadcastChannel === 'undefined';
  });

  const [vendorUser, setVendorUser] = useState(() => {
    const initialSession = readStoredAuthSession();
    const initialRole = normalizeRole(initialSession?.user?.role);
    if (!initialSession?.isAuthenticated || initialRole !== 'vendor') {
      return INITIAL_VENDOR_PROFILE;
    }
    const ownerKey = resolveVendorOwnerKey(initialSession.user, initialSession.token);
    let storedOwner = null;
    try {
      storedOwner = window.localStorage.getItem(VENDOR_ACTIVE_OWNER_KEY);
    } catch {
      storedOwner = null;
    }
    if (!ownerKey || (storedOwner && storedOwner !== ownerKey)) {
      clearVendorScopedStorage();
      return {
        ...INITIAL_VENDOR_PROFILE,
        ownerName: initialSession.user?.fullName || '',
        mobileNumber: initialSession.user?.mobile || initialSession.user?.contactNumber || '',
        email: initialSession.user?.email || '',
      };
    }
    const raw = readStorage(STORAGE_KEYS.VENDOR_PROFILE, INITIAL_VENDOR_PROFILE);
    if (
      raw &&
      (raw.businessName === 'Sri Rayalaseema Agri Commodities & Processing Pvt. Ltd.' ||
        raw.gstNumber === '37AABCS1429B1Z5')
    ) {
      return INITIAL_VENDOR_PROFILE;
    }
    return raw || INITIAL_VENDOR_PROFILE;
  });

  const isAuthenticated = Boolean(authSession?.isAuthenticated && authSession?.user);
  const token = authSession?.token || null;

  const currentUser = useMemo(() => {
    if (!authSession?.user) return null;
    return {
      ...authSession.user,
      role: normalizeRole(authSession.user.role),
    };
  }, [authSession]);

  const role = currentUser?.role || null;

  const logout = useCallback((options = {}) => {
    const shouldBroadcast = options?.broadcast !== false;
    const activeRefreshToken =
      authSession?.refreshToken || getStoredRefreshToken();
    if (!options?.skipRemote && activeRefreshToken) {
      logoutSession(activeRefreshToken).catch(() => {});
    }
    setAuthSession(EMPTY_AUTH_SESSION);
    clearAllAuthTokens();
    clearVendorScopedStorage();
    try {
      window.localStorage.removeItem(VENDOR_ACTIVE_OWNER_KEY);
    } catch {
      // Ignore storage errors
    }
    setVendorUser(INITIAL_VENDOR_PROFILE);
    if (shouldBroadcast && typeof BroadcastChannel !== 'undefined') {
      try {
        const ch = new BroadcastChannel(AUTH_CHANNEL_NAME);
        ch.postMessage({ type: 'LOGOUT' });
        ch.close();
      } catch {
        // Ignore BroadcastChannel errors
      }
    }
  }, [authSession?.refreshToken]);

  const login = useCallback((userData = null) => {
    const resolvedRole = normalizeRole(userData?.role);
    if (!userData || !resolvedRole) {
      return null;
    }

    const sanitizedUser = { ...userData };
    delete sanitizedUser.password;
    delete sanitizedUser.confirmPassword;

    const contactNum =
      sanitizedUser.mobile ||
      sanitizedUser.contactNumber ||
      sanitizedUser.phone ||
      '';

    const accessToken =
      sanitizedUser.accessToken || sanitizedUser.token || null;
    const refreshToken =
      sanitizedUser.refreshToken || null;
    const tokenType = sanitizedUser.tokenType || 'Bearer';
    const expiresAt = sanitizedUser.expiresAt || null;
    const refreshTokenExpiresAt = sanitizedUser.refreshTokenExpiresAt || null;

    const nextSession = {
      isAuthenticated: true,
      token: accessToken,
      rememberMe: Boolean(userData.rememberMe),
      refreshToken,
      tokenType,
      expiresAt,
      refreshTokenExpiresAt,
      user: {
        ...sanitizedUser,
        mobile: contactNum,
        contactNumber: contactNum,
        phone: contactNum,
        role: resolvedRole,
      },
    };

    setAuthSession(nextSession);
    writeAuthSession(nextSession);
    saveAuthTokens({
      accessToken,
      refreshToken,
      expiresAt,
      refreshTokenExpiresAt,
      role: resolvedRole,
      rememberMe: nextSession.rememberMe,
    });

    if (resolvedRole === 'vendor') {
      const nextOwnerKey = resolveVendorOwnerKey(nextSession.user, accessToken);
      let prevOwnerKey = null;
      try {
        prevOwnerKey = window.localStorage.getItem(VENDOR_ACTIVE_OWNER_KEY);
      } catch {
        prevOwnerKey = null;
      }
      const isDifferentVendor = !nextOwnerKey || !prevOwnerKey || prevOwnerKey !== nextOwnerKey;
      if (isDifferentVendor) {
        clearVendorScopedStorage();
      }
      try {
        if (nextOwnerKey) {
          window.localStorage.setItem(VENDOR_ACTIVE_OWNER_KEY, nextOwnerKey);
        }
      } catch {
        // Ignore storage errors
      }
      setVendorUser((prev) => {
        const baseProfile = isDifferentVendor ? INITIAL_VENDOR_PROFILE : prev;
        const nextVendor = {
          ...baseProfile,
          ownerName: sanitizedUser.fullName || baseProfile.ownerName || '',
          mobileNumber: contactNum || baseProfile.mobileNumber || '',
          email: sanitizedUser.email || baseProfile.email || '',
        };
        writeStorage(STORAGE_KEYS.VENDOR_PROFILE, nextVendor);
        return nextVendor;
      });
    }

    return nextSession.user;
  }, []);

  // Verify stored JWT token against GET /api/v1/role-access/profile on session load
  useEffect(() => {
    if (!isAuthenticated || !token) return undefined;

    const tracker = { active: true };
    fetchAuthenticatedProfile()
      .then((profile) => {
        if (!tracker.active || !profile?.success) return;
        const verifiedRole = normalizeRole(profile.role);
        if (!verifiedRole) return;

        setAuthSession((prev) => {
          if (!prev?.isAuthenticated) return prev;
          const contactNum =
            prev.user?.mobileVerifiedViaOtp && prev.user?.mobile
              ? prev.user.mobile
              : profile.mobile ||
                prev.user?.mobile ||
                prev.user?.contactNumber ||
                '';
          const updatedSession = {
            ...prev,
            user: {
              ...prev.user,
              userId: profile.userId ?? prev.user?.userId,
              fullName: profile.fullName || prev.user?.fullName || '',
              email: profile.email ?? prev.user?.email ?? null,
              mobile: contactNum,
              contactNumber: contactNum,
              phone: contactNum,
              role: verifiedRole,
            },
          };
          writeAuthSession(updatedSession);
          return updatedSession;
        });
      })
      .catch(async (err) => {
        if (!tracker.active) return;
        if (err?.status === 401) {
          const storedRefresh = getStoredRefreshToken();
          if (storedRefresh) {
            try {
              const refreshed = await refreshSession(storedRefresh);
              if (tracker.active && refreshed?.accessToken) {
                setAuthSession((prev) => {
                  if (!prev?.isAuthenticated) return prev;
                  const updated = {
                    ...prev,
                    token: refreshed.accessToken,
                    refreshToken: refreshed.refreshToken || prev.refreshToken,
                    expiresAt: refreshed.expiresAt || prev.expiresAt,
                    refreshTokenExpiresAt:
                      refreshed.refreshTokenExpiresAt || prev.refreshTokenExpiresAt,
                  };
                  writeAuthSession(updated);
                  return updated;
                });
                return;
              }
            } catch {
              // Fall through to logout
            }
          }
          logout();
        }
      });

    return () => {
      tracker.active = false;
    };
  }, [isAuthenticated, token, logout]);

  const switchPortalRole = useCallback((targetRole) => {
    const normalized = normalizeRole(targetRole);
    if (!normalized) return;
    setAuthSession((prev) => {
      const nextSession = {
        ...(prev || EMPTY_AUTH_SESSION),
        isAuthenticated: true,
        user: {
          ...(prev?.user || {
            contactNumber: '',
            fullName: '',
          }),
          role: normalized,
        },
      };
      writeAuthSession(nextSession);
      return nextSession;
    });
  }, []);

  const updateUserMobile = useCallback((newMobile) => {
    const cleanedMobile = String(newMobile || '').replace(/\D/g, '');
    if (!/^[6-9]\d{9}$/.test(cleanedMobile)) return;

    setAuthSession((prev) => {
      if (!prev?.user) return prev;
      if (
        prev.user.mobile === cleanedMobile &&
        prev.user.contactNumber === cleanedMobile &&
        prev.user.phone === cleanedMobile &&
        prev.user.mobileVerifiedViaOtp === true
      ) {
        return prev;
      }
      const nextSession = {
        ...prev,
        user: {
          ...prev.user,
          mobile: cleanedMobile,
          contactNumber: cleanedMobile,
          phone: cleanedMobile,
          mobileVerifiedViaOtp: true,
        },
      };
      writeAuthSession(nextSession);
      return nextSession;
    });
  }, []);

  const updateVendorProfile = useCallback(
    (updates) => {
      setVendorUser((prev) => {
        const next = {
          ...prev,
          ...updates,
          bankDetails: updates.bankDetails
            ? { ...(prev.bankDetails || {}), ...updates.bankDetails }
            : prev.bankDetails,
          updatedAt: new Date().toISOString().slice(0, 10),
        };
        writeStorage(STORAGE_KEYS.VENDOR_PROFILE, next);
        return next;
      });

      if (updates?.mobileNumber) {
        updateUserMobile(updates.mobileNumber);
      }
    },
    [updateUserMobile]
  );

  // Cross-tab same-origin session sharing & logout sync via BroadcastChannel.
  // Keeps Remember Me=false sessions strictly in sessionStorage (never persisted to localStorage).
  useEffect(() => {
    if (typeof window === 'undefined' || typeof BroadcastChannel === 'undefined') {
      setIsInitializing(false);
      setAuthReady(true);
      return undefined;
    }

    const channel = new BroadcastChannel(AUTH_CHANNEL_NAME);
    let resolved = Boolean(authSession?.isAuthenticated);
    let timeoutId = null;

    const handleMessage = (event) => {
      const data = event?.data;
      if (!data || typeof data !== 'object') return;

      if (data.type === 'LOGOUT') {
        logout({ broadcast: false, skipRemote: true });
        return;
      }

      if (data.type === 'SESSION_REQUEST' && authSession?.isAuthenticated && authSession?.user) {
        channel.postMessage({
          type: 'SESSION_RESPONSE',
          session: {
            isAuthenticated: true,
            token: authSession.token,
            rememberMe: Boolean(authSession.rememberMe),
            refreshToken: authSession.refreshToken,
            tokenType: authSession.tokenType || 'Bearer',
            expiresAt: authSession.expiresAt || null,
            refreshTokenExpiresAt: authSession.refreshTokenExpiresAt || null,
            user: authSession.user,
          },
        });
        return;
      }

      if (data.type === 'SESSION_RESPONSE' && !resolved && data.session?.isAuthenticated && data.session?.user) {
        const incoming = data.session;
        const resolvedRole = normalizeRole(incoming.user.role);
        if (!resolvedRole) return;
        resolved = true;
        if (timeoutId) {
          clearTimeout(timeoutId);
          timeoutId = null;
        }
        const restored = {
          ...incoming,
          user: {
            ...incoming.user,
            role: resolvedRole,
          },
        };
        setAuthSession(restored);
        // Store in this tab's sessionStorage only (do not silently promote non-persistent login)
        writeAuthSession(restored);
        saveAuthTokens({
          accessToken: restored.token,
          refreshToken: restored.refreshToken,
          expiresAt: restored.expiresAt,
          refreshTokenExpiresAt: restored.refreshTokenExpiresAt,
          role: resolvedRole,
          rememberMe: Boolean(restored.rememberMe),
        });
        setIsInitializing(false);
        setAuthReady(true);
      }
    };

    channel.addEventListener('message', handleMessage);

    if (!authSession?.isAuthenticated) {
      channel.postMessage({ type: 'SESSION_REQUEST' });
      timeoutId = window.setTimeout(() => {
        if (!resolved) {
          resolved = true;
          setIsInitializing(false);
          setAuthReady(true);
        }
      }, 450);
    } else {
      setIsInitializing(false);
      setAuthReady(true);
    }

    return () => {
      if (timeoutId) clearTimeout(timeoutId);
      channel.removeEventListener('message', handleMessage);
      channel.close();
    };
  }, [authSession?.isAuthenticated, authSession?.token, authSession?.rememberMe, authSession?.refreshToken, authSession?.tokenType, authSession?.expiresAt, authSession?.refreshTokenExpiresAt, authSession?.user, logout]);

  const value = useMemo(
    () => ({
      isAuthenticated,
      isInitializing,
      authReady,
      token,
      user: currentUser,
      role,
      vendorUser,
      login,
      switchPortalRole,
      logout,
      updateVendorProfile,
      updateUserMobile,
    }),
    [
      isAuthenticated,
      isInitializing,
      authReady,
      token,
      currentUser,
      role,
      vendorUser,
      login,
      switchPortalRole,
      logout,
      updateVendorProfile,
      updateUserMobile,
    ]
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export default AuthProvider;

