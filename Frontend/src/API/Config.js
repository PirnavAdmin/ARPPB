import axios from "axios";

export const AUTH_TOKEN_STORAGE_KEY = "arppb_auth_token_v1";
export const AUTH_REFRESH_TOKEN_STORAGE_KEY = "arppb_refresh_token_v1";
export const AUTH_SESSION_STORAGE_KEY = "arppb_auth_session_v1";
export const ROLE_TOKENS_STORAGE_KEY = "arppb_role_tokens_v1";

export const COMMON_API_BASE_URL =
    import.meta.env?.VITE_API_BASE_URL ||
    "https://zodiac-excursion-rendition.ngrok-free.dev";
export const FARMER_CROPS_API_BASE_URL =
    import.meta.env?.VITE_FARMER_CROPS_API_BASE_URL ||
    COMMON_API_BASE_URL;

export const FARMER_SALES_API_BASE_URL = COMMON_API_BASE_URL;
export const REMOTE_API_BASE_URL = COMMON_API_BASE_URL;

// In the browser on localhost (Vite dev/preview), use relative URLs ("")
// so requests to /api/... go through Vite's same-origin proxy in vite.config.js
// and avoid browser CORS preflight blocks from the remote ngrok/Kestrel server.
const isBrowserLocalhost =
    typeof window !== "undefined" &&
    (window.location.hostname === "localhost" ||
        window.location.hostname === "127.0.0.1");

export const API_BASE_URL = isBrowserLocalhost ? "" : COMMON_API_BASE_URL;

const ROLE_CLAIM_URI = "http://schemas.microsoft.com/ws/2008/06/identity/claims/role";
const NAME_ID_CLAIM_URI = "http://schemas.xmlsoap.org/ws/2005/05/identity/claims/nameidentifier";

let pendingRefreshPromise = null;

export function parseJwtClaims(token) {
    if (!token || typeof token !== "string") return null;
    try {
        const parts = token.split(".");
        if (parts.length < 2) return null;
        const base64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
        const padded = base64.padEnd(base64.length + ((4 - (base64.length % 4)) % 4), "=");
        const json =
            typeof window !== "undefined" && typeof window.atob === "function"
                ? window.atob(padded)
                : Buffer.from(padded, "base64").toString("utf8");
        const payload = JSON.parse(json);
        const role = payload[ROLE_CLAIM_URI] || payload.role || null;
        const userId = payload[NAME_ID_CLAIM_URI] || payload.sub || payload.userId || null;
        const exp = payload.exp ? Number(payload.exp) * 1000 : null;
        return { role, userId: userId ? Number(userId) : null, exp, raw: payload };
    } catch {
        return null;
    }
}

export function isJwtTokenValid(token, requiredRole = null) {
    const claims = parseJwtClaims(token);
    if (!claims) return false;
    if (claims.exp && claims.exp <= Date.now() + 15000) return false;
    if (requiredRole && claims.role && String(claims.role).toLowerCase() !== String(requiredRole).toLowerCase()) {
        return false;
    }
    return true;
}

export function getRequiredRoleForUrl(url = "") {
    if (!url || typeof url !== "string") return null;
    const u = url.toLowerCase();
    if (u.startsWith("/api/v1/auth") || u.startsWith("/api/v1/registration")) return null;
    if (u.startsWith("/api/v1/role-access/farmer") || u.startsWith("/api/v1/farmer/")) return "Farmer";
    if (u.startsWith("/api/v1/role-access/customer") || u.startsWith("/api/customer/") || u.startsWith("/api/v1/customer/")) return "Customer";
    if (u.startsWith("/api/v1/role-access/middleman") || u.startsWith("/api/v1/middleman") || u.startsWith("/api/v1/notifications")) return "Middleman";
    if (u.startsWith("/api/v1/role-access/vendor") || u.startsWith("/api/v1/vendor/") || u.startsWith("/api/vendor-profile")) return "Vendor";
    return null;
}

function readRoleTokensMap(storage = getAuthStorage()) {
    try {
        if (!storage) return {};
        const raw = storage.getItem(ROLE_TOKENS_STORAGE_KEY);
        return raw ? JSON.parse(raw) || {} : {};
    } catch {
        return {};
    }
}

function getAuthStorage(rememberMe = null) {
    if (typeof window === "undefined") return null;
    if (rememberMe === true) return window.localStorage;
    if (rememberMe === false) return window.sessionStorage;
    return window.sessionStorage.getItem(AUTH_SESSION_STORAGE_KEY)
        ? window.sessionStorage
        : window.localStorage;
}

export function writeAuthSession(session, rememberMe = session?.rememberMe) {
    try {
        if (typeof window === "undefined") return;
        const storage = getAuthStorage(rememberMe);
        if (!storage) return;

        if (typeof rememberMe === "boolean") {
            const otherStorage =
                storage === window.localStorage ? window.sessionStorage : window.localStorage;
            otherStorage.removeItem(AUTH_SESSION_STORAGE_KEY);
            otherStorage.removeItem(AUTH_TOKEN_STORAGE_KEY);
            otherStorage.removeItem(AUTH_REFRESH_TOKEN_STORAGE_KEY);
            otherStorage.removeItem(ROLE_TOKENS_STORAGE_KEY);
        }

        storage.setItem(AUTH_SESSION_STORAGE_KEY, JSON.stringify(session));
    } catch {
        // Ignore storage errors
    }
}

export function cacheRoleToken(token, explicitRole = null, targetStorage = null) {
    if (!token) return;
    try {
        const storage = targetStorage || getAuthStorage();
        if (!storage) return;
        const claims = parseJwtClaims(token);
        const role = explicitRole || claims?.role;
        if (!role) return;
        const normalizedKey =
            String(role).charAt(0).toUpperCase() + String(role).slice(1).toLowerCase();
        const map = readRoleTokensMap(storage);
        map[normalizedKey] = token;
        storage.setItem(ROLE_TOKENS_STORAGE_KEY, JSON.stringify(map));
    } catch {
        // Ignore storage errors
    }
}

export function getStoredRefreshToken() {
    try {
        if (typeof window === "undefined") return null;
        for (const storage of [window.sessionStorage, window.localStorage]) {
            const direct = storage.getItem(AUTH_REFRESH_TOKEN_STORAGE_KEY);
            if (direct) return direct;
            const rawSession = storage.getItem(AUTH_SESSION_STORAGE_KEY);
            if (rawSession) {
                const parsed = JSON.parse(rawSession);
                const refreshToken =
                    parsed?.refreshToken || parsed?.user?.refreshToken || null;
                if (refreshToken) return refreshToken;
            }
        }
        return null;
    } catch {
        return null;
    }
}

export function saveAuthTokens({
    accessToken,
    refreshToken,
    expiresAt,
    refreshTokenExpiresAt,
    role,
    rememberMe,
} = {}) {
    try {
        if (typeof window === "undefined") return;
        const storage = getAuthStorage(rememberMe);
        if (!storage) return;

        if (typeof rememberMe === "boolean") {
            const otherStorage =
                storage === window.localStorage ? window.sessionStorage : window.localStorage;
            otherStorage.removeItem(AUTH_SESSION_STORAGE_KEY);
            otherStorage.removeItem(AUTH_TOKEN_STORAGE_KEY);
            otherStorage.removeItem(AUTH_REFRESH_TOKEN_STORAGE_KEY);
            otherStorage.removeItem(ROLE_TOKENS_STORAGE_KEY);
        }

        if (accessToken) {
            storage.setItem(AUTH_TOKEN_STORAGE_KEY, accessToken);
            cacheRoleToken(accessToken, role || null, storage);
        }
        if (refreshToken) {
            storage.setItem(AUTH_REFRESH_TOKEN_STORAGE_KEY, refreshToken);
        }
        const rawSession = storage.getItem(AUTH_SESSION_STORAGE_KEY);
        if (rawSession) {
            const parsed = JSON.parse(rawSession);
            if (parsed && typeof parsed === "object") {
                const updated = {
                    ...parsed,
                    token: accessToken || parsed.token,
                    accessToken: accessToken || parsed.accessToken,
                    refreshToken: refreshToken || parsed.refreshToken,
                    expiresAt: expiresAt || parsed.expiresAt,
                    refreshTokenExpiresAt: refreshTokenExpiresAt || parsed.refreshTokenExpiresAt,
                    user: parsed.user
                        ? {
                              ...parsed.user,
                              accessToken: accessToken || parsed.user.accessToken,
                              refreshToken: refreshToken || parsed.user.refreshToken,
                              expiresAt: expiresAt || parsed.user.expiresAt,
                              refreshTokenExpiresAt:
                                  refreshTokenExpiresAt || parsed.user.refreshTokenExpiresAt,
                          }
                        : parsed.user,
                };
                storage.setItem(AUTH_SESSION_STORAGE_KEY, JSON.stringify(updated));
            }
        }
    } catch {
        // Ignore storage errors
    }
}

export function clearAllAuthTokens() {
    try {
        if (typeof window === "undefined") return;
        for (const storage of [window.sessionStorage, window.localStorage]) {
            storage.removeItem(AUTH_SESSION_STORAGE_KEY);
            storage.removeItem(AUTH_TOKEN_STORAGE_KEY);
            storage.removeItem(AUTH_REFRESH_TOKEN_STORAGE_KEY);
            storage.removeItem(ROLE_TOKENS_STORAGE_KEY);
        }
    } catch {
        // Ignore storage errors
    }
}

export async function refreshAccessToken() {
    const refreshToken = getStoredRefreshToken();
    if (!refreshToken) return null;

    if (pendingRefreshPromise) {
        return pendingRefreshPromise;
    }

    const baseUrl = isBrowserLocalhost ? "" : COMMON_API_BASE_URL;
    const defaultHeaders = {
        "Content-Type": "application/json",
        "ngrok-skip-browser-warning": "true",
    };

    pendingRefreshPromise = (async () => {
        try {
            const res = await axios.post(
                `${baseUrl}/api/v1/Auth/refresh`,
                { refreshToken },
                { headers: defaultHeaders }
            );
            const data = res?.data?.data ?? res?.data ?? null;
            const nextAccessToken = data?.accessToken || data?.token || null;
            const nextRefreshToken = data?.refreshToken || refreshToken;
            if (!nextAccessToken) return null;

            saveAuthTokens({
                accessToken: nextAccessToken,
                refreshToken: nextRefreshToken,
                expiresAt: data?.expiresAt || null,
                refreshTokenExpiresAt: data?.refreshTokenExpiresAt || null,
                role: data?.role || null,
            });

            return nextAccessToken;
        } catch {
            return null;
        } finally {
            pendingRefreshPromise = null;
        }
    })();

    return pendingRefreshPromise;
}

export function getStoredAuthToken(requiredRole = null) {
    try {
        if (typeof window === "undefined") return null;
        for (const storage of [window.sessionStorage, window.localStorage]) {
            const directToken = storage.getItem(AUTH_TOKEN_STORAGE_KEY);
            let sessionToken = null;
            const rawSession = storage.getItem(AUTH_SESSION_STORAGE_KEY);
            if (rawSession) {
                const parsed = JSON.parse(rawSession);
                sessionToken =
                    parsed?.token || parsed?.accessToken || parsed?.user?.accessToken || null;
            }

            const primaryToken = directToken || sessionToken;
            if (primaryToken) {
                cacheRoleToken(primaryToken, null, storage);
                if (!requiredRole || isJwtTokenValid(primaryToken, requiredRole)) {
                    return primaryToken;
                }
            }
        }

        if (requiredRole) {
            for (const storage of [window.sessionStorage, window.localStorage]) {
                const raw = storage.getItem(ROLE_TOKENS_STORAGE_KEY);
                const map = raw ? JSON.parse(raw) || {} : {};
                const roleToken = map[requiredRole];
                if (roleToken && isJwtTokenValid(roleToken, requiredRole)) {
                    return roleToken;
                }
            }
        }

        return null;
    } catch {
        return null;
    }
}

/**
 * Resolves the common Base URL for all four portals' My Profile APIs.
 */
export function getProfileBaseURL() {
    return COMMON_API_BASE_URL;
}

/**
 * Resolves the Base URL for Farmer Crops APIs.
 */
export function getFarmerCropsBaseURL() {
    return COMMON_API_BASE_URL;
}

/**
 * Resolves the Base URL for Farmer Sales & OTP APIs.
 */
export function getFarmerSalesBaseURL() {
    return FARMER_SALES_API_BASE_URL;
}
const api = axios.create({
    baseURL: API_BASE_URL,
    timeout: 25000,
    headers: {
        "Content-Type": "application/json",
        "ngrok-skip-browser-warning": "true",
    },
});

// Concurrency limiter to avoid flooding the ngrok / Vite proxy tunnel with simultaneous TLS requests
const MAX_CONCURRENT_REQUESTS = 4;
let activeRequestsCount = 0;
const requestQueue = [];

function acquireRequestSlot() {
    if (activeRequestsCount < MAX_CONCURRENT_REQUESTS) {
        activeRequestsCount++;
        return Promise.resolve();
    }
    return new Promise((resolve) => {
        requestQueue.push(resolve);
    });
}

function releaseRequestSlot() {
    if (requestQueue.length > 0) {
        const nextResolve = requestQueue.shift();
        nextResolve();
    } else {
        activeRequestsCount = Math.max(0, activeRequestsCount - 1);
    }
}

function isRetryableRead(config) {
    const method = String(config?.method || "get").toLowerCase();
    return ["get", "head", "options"].includes(method);
}

api.interceptors.request.use(
    async (config) => {
        if (typeof config.url === "function") {
            config.url = config.url.path || config.url.toString();
        } else if (config.url && typeof config.url === "object" && config.url.path) {
            if (config.url.method && !config.method) {
                config.method = config.url.method;
            }
            config.url = config.url.path;
        }

        if (typeof config.url === "string" && config.url.startsWith("/api/vendor-profile")) {
            config.url = config.url.replace(/^\/api\/vendor-profile/, "/api/v1/vendor/profile");
        }

        const requiredRole = getRequiredRoleForUrl(config.url || "");
        const token = getStoredAuthToken(requiredRole);

        await acquireRequestSlot();
        config._hasAcquiredSlot = true;

        if (token && config.headers) {
            config.headers.Authorization = `Bearer ${token}`;
        }

        // Prevent stale userId query param mismatch on /api/v1/farmer/... endpoints
        if (
            requiredRole === "Farmer" &&
            token &&
            config.params &&
            config.params.userId !== undefined
        ) {
            const claims = parseJwtClaims(token);
            if (claims?.userId && Number(config.params.userId) !== Number(claims.userId)) {
                config.params = { ...config.params, userId: claims.userId };
            }
        }

        if (config._retriedViaProxy || isBrowserLocalhost) {
            config.baseURL = "";
        } else {
            config.baseURL = COMMON_API_BASE_URL;
        }

        return config;
    },
    (error) => Promise.reject(error)
);

api.interceptors.response.use(
    (response) => {
        if (response?.config?._hasAcquiredSlot) {
            response.config._hasAcquiredSlot = false;
            releaseRequestSlot();
        }
        const accessToken =
            response?.data?.data?.accessToken ||
            response?.data?.accessToken ||
            null;
        if (accessToken) {
            cacheRoleToken(accessToken);
        }
        return response;
    },
    async (error) => {
        const originalConfig = error?.config;
        if (originalConfig?._hasAcquiredSlot) {
            originalConfig._hasAcquiredSlot = false;
            releaseRequestSlot();
        }
        const status = error?.response?.status;
        const retryableRead = isRetryableRead(originalConfig);

        if (
            originalConfig &&
            !originalConfig._retriedWithFreshToken &&
            (status === 401 || status === 403)
        ) {
            const urlLower = String(originalConfig.url || "").toLowerCase();
            const isAuthRefreshOrLogout =
                urlLower.includes("/api/v1/auth/refresh") ||
                urlLower.includes("/api/v1/auth/logout") ||
                urlLower.includes("/api/v1/auth/login");

            if (!isAuthRefreshOrLogout) {
                originalConfig._retriedWithFreshToken = true;

                // 1. On 401, first try rotating the logged-in user's real refresh token via POST /api/v1/Auth/refresh
                let freshToken = null;
                if (status === 401 && getStoredRefreshToken()) {
                    freshToken = await refreshAccessToken();
                }

                if (freshToken) {
                    originalConfig.headers = originalConfig.headers || {};
                    originalConfig.headers.Authorization = `Bearer ${freshToken}`;
                    return api.request(originalConfig);
                }
            }
        }

        // If a proxy request suffered a transient socket reset (502/504 or network drop), retry once directly
        if (
            originalConfig &&
            retryableRead &&
            !originalConfig._retriedOnSocketReset &&
            (!error.response || status === 502 || status === 504)
        ) {
            originalConfig._retriedOnSocketReset = true;
            await new Promise((r) => setTimeout(r, 250));
            return api.request(originalConfig);
        }

        if (
            isBrowserLocalhost &&
            originalConfig &&
            retryableRead &&
            !originalConfig._retriedViaProxy &&
            !error.response &&
            originalConfig.baseURL &&
            originalConfig.baseURL !== ""
        ) {
            originalConfig._retriedViaProxy = true;
            originalConfig.baseURL = "";
            return api.request(originalConfig);
        }
        return Promise.reject(error);
    }
);

export default api;
