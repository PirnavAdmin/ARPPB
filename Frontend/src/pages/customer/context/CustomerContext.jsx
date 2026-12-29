import { useState, useEffect, useMemo, useCallback, useRef } from 'react';
import { useLocation } from 'react-router-dom';
import dayjs from 'dayjs';
import { toast } from 'sonner';
import { CustomerContext } from './context';
import {
  CUSTOMER_STORAGE_KEYS,
  CATEGORY_CATALOG,
  INITIAL_PRODUCTS,
  INITIAL_CUSTOMER_PROFILE,
  INITIAL_CART,
  INITIAL_ORDERS,
  INITIAL_PURCHASE_HISTORY,
  INITIAL_OTP_CONFIRMATIONS,
  INITIAL_NOTIFICATIONS,
} from '../data/customerData';
import { useAuth } from '../../../hooks/useAuth';
import { getStoredAuthToken } from '../../../API/Config';
import customerFarmerCartService from '../../../services/customer/customerFarmerCartService';
import {
  fetchCustomerProfile,
  updateCustomerProfileApi,
  createCustomerAddressApi,
  updateCustomerAddressApi,
  setDefaultCustomerAddressApi,
  deleteCustomerAddressApi,
  mapCustomerDtoToProfile,
} from '../../../services/profileService';
import {
  fetchMarketplaceCategories,
  fetchMarketplaceProducts,
} from '../../../services/customer/customerMarketplaceService';
import {
  fetchCustomerCart,
  addToCustomerCartApi,
  updateCustomerCartItemApi,
  removeCustomerCartItemApi,
  clearCustomerCartApi,
  checkoutUnifiedCustomerCart,
} from '../../../services/customer/customerCartService';
import {
  fetchCustomerOrders,
} from '../../../services/customer/customerOrderService';
import {
  fetchCustomerPurchases,
} from '../../../services/customer/customerPurchaseService';
import {
  fetchCustomerConfirmations,
  verifyCustomerOtpApi,
  resendCustomerOtpApi,
  rejectCustomerOtpApi,
} from '../../../services/customer/customerConfirmationService';
import {
  fetchCustomerNotifications,
  markCustomerNotificationReadApi,
  markAllCustomerNotificationsReadApi,
  deleteCustomerNotificationApi,
} from '../../../services/customer/customerNotificationService';
import {
  fetchCustomerDashboardSummary,
} from '../../../services/customer/customerDashboardService';
import {
  fetchCustomerCartPaymentOptions,
  submitCustomerOrderPaymentReferenceApi,
} from '../../../services/customer/customerPaymentService';
import {
  mapBackendProductToUiProduct,
  mapBackendCategoryToUiCategory,
  mapBackendOrderToUiOrder,
  mapBackendPurchaseToUiPurchase,
  mapBackendConfirmationToUiConfirmation,
  mapBackendNotificationToUiNotification,
  normalizeSellerType,
} from '../data/customerDtoAdapter';
import { resolveProductImage } from '../data/productImageResolver';

function readStoredJson(key, fallback) {
  try {
    const raw = localStorage.getItem(key);
    if (!raw) return fallback;
    return JSON.parse(raw);
  } catch {
    return fallback;
  }
}

function writeStoredJson(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // Optional persistence
  }
}

function stripOtpSecretsFromConfirmation(confirmation = {}) {
  const { activeOtpCode: _activeOtpCode, demoOtpCode: _demoOtpCode, ...safeConfirmation } = confirmation;
  return safeConfirmation;
}

function clearLegacyStoredDemoOtpCodes(userStorageKey = null) {
  const keysToClean = [CUSTOMER_STORAGE_KEYS.CONFIRMATIONS];
  if (userStorageKey && userStorageKey !== CUSTOMER_STORAGE_KEYS.CONFIRMATIONS) {
    keysToClean.push(userStorageKey);
  }

  keysToClean.forEach((key) => {
    try {
      const raw = localStorage.getItem(key);
      if (!raw) return;
      const stored = JSON.parse(raw);
      if (!Array.isArray(stored)) return;
      writeStoredJson(key, stored.map(stripOtpSecretsFromConfirmation));
    } catch {
      // Leave untouched
    }
  });
}

function buildCompositeProductKey(sellerType, sellerProductId) {
  const normType = normalizeSellerType(sellerType);
  return `${normType}:${sellerProductId}`;
}

const ACTIVE_CUSTOMER_ORDER_STATUSES = new Set([
  'New',
  'Confirmed',
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
]);

function normalizeInitialProducts(list = []) {
  return list.map((p) => {
    const sellerType = normalizeSellerType(p.sellerType, p.sellerCategory);
    const sellerProductId = p.sellerProductId ?? p.id;
    return {
      ...p,
      sellerType,
      sellerProductId,
      productKey: buildCompositeProductKey(sellerType, sellerProductId),
    };
  });
}

export function CustomerProvider({ children }) {
  const { user, token, updateUserMobile } = useAuth();
  const authKey = String(
    user?.userId || user?.entityCode || user?.fullName || user?.mobile || user?.contactNumber || ''
  );
  return (
    <CustomerProviderState
      key={authKey || 'anonymous-customer'}
      authKey={authKey}
      token={token}
      user={user}
      updateUserMobile={updateUserMobile}
    >
      {children}
    </CustomerProviderState>
  );
}

function CustomerProviderState({ children, authKey, token, user, updateUserMobile }) {
  const storageKey = useCallback(
    (key) => (authKey ? `${key}_${encodeURIComponent(authKey)}` : key),
    [authKey]
  );

  useEffect(() => {
    clearLegacyStoredDemoOtpCodes(storageKey(CUSTOMER_STORAGE_KEYS.CONFIRMATIONS));
  }, [storageKey]);

  const [profile, setProfile] = useState(() => {
    const authName = user?.fullName || user?.name || '';
    const authMobile = user?.mobile || user?.contactNumber || '';
    const authEmail = user?.email || '';
    const authCustomerId = user?.entityCode || (user?.userId ? `CUS-${user.userId}` : INITIAL_CUSTOMER_PROFILE.customerId);
    const saved = readStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.PROFILE), null);

    const SAMPLE_LABELS = ['Primary Warehouse', 'Godown Branch (Brodipet)'];
    const SAMPLE_DEFAULTS = {
      mobileNumber: '9876543210',
      address: 'Plot 14, Market Yard Road, Autonagar',
      district: 'Guntur',
      state: 'Andhra Pradesh',
      pinCode: '522001',
    };

    if (saved && saved.authKey === authKey && saved.fullName) {
      const savedAddresses = Array.isArray(saved.deliveryAddresses) ? saved.deliveryAddresses : [];
      const filteredAddresses = savedAddresses.filter((a) => !SAMPLE_LABELS.includes(a.label));
      const cleaned = { ...saved, deliveryAddresses: filteredAddresses };
      Object.entries(SAMPLE_DEFAULTS).forEach(([key, sampleValue]) => {
        if (cleaned[key] === sampleValue) {
          cleaned[key] = '';
        }
      });
      return cleaned;
    }

    return {
      ...INITIAL_CUSTOMER_PROFILE,
      authKey,
      customerId: authCustomerId || '',
      fullName: authName || '',
      email: authEmail || '',
      mobileNumber: authMobile || '',
    };
  });

  const customerName = user?.fullName || user?.name || profile?.fullName || 'Customer';

  // State for Marketplace Catalog
  const [categories, setCategories] = useState(CATEGORY_CATALOG);
  const [products, setProducts] = useState(() => (token ? [] : normalizeInitialProducts(INITIAL_PRODUCTS)));
  const [marketplaceLoading, setMarketplaceLoading] = useState(false);
  const [marketplaceError, setMarketplaceError] = useState('');

  // State for User Domains
  const [cart, setCart] = useState(() => readStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.CART), token ? [] : INITIAL_CART));
  const [cartLoaded, setCartLoaded] = useState(() => !token);
  const [cartLoading, setCartLoading] = useState(false);
  const [cartError, setCartError] = useState('');
  const [checkoutLoading, setCheckoutLoading] = useState(false);
  const [checkoutError, setCheckoutError] = useState('');
  const checkoutIdempotencyKeyRef = useRef('');
  const removingCartKeysRef = useRef(new Set());
  const [orders, setOrders] = useState(() => readStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.ORDERS), token ? [] : INITIAL_ORDERS));
  const [ordersLoading, setOrdersLoading] = useState(false);
  const [ordersError, setOrdersError] = useState('');
  const [purchaseHistory, setPurchaseHistory] = useState(() =>
    readStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.PURCHASE_HISTORY), token ? [] : INITIAL_PURCHASE_HISTORY)
  );
  const [confirmations, setConfirmations] = useState(() =>
    readStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.CONFIRMATIONS), token ? [] : INITIAL_OTP_CONFIRMATIONS)
  );
  const [notifications, setNotifications] = useState(() =>
    readStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.NOTIFICATIONS), token ? [] : INITIAL_NOTIFICATIONS)
  );
  const [dashboardMetrics, setDashboardMetrics] = useState(null);

  // Persist Customer-isolated state to localStorage
  useEffect(() => {
    writeStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.PROFILE), profile);
  }, [profile, storageKey]);

  useEffect(() => {
    writeStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.CART), cart);
  }, [cart, storageKey]);

  useEffect(() => {
    writeStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.ORDERS), orders);
  }, [orders, storageKey]);

  useEffect(() => {
    writeStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.PURCHASE_HISTORY), purchaseHistory);
  }, [purchaseHistory, storageKey]);

  useEffect(() => {
    writeStoredJson(
      storageKey(CUSTOMER_STORAGE_KEYS.CONFIRMATIONS),
      confirmations.map(stripOtpSecretsFromConfirmation)
    );
  }, [confirmations, storageKey]);

  useEffect(() => {
    writeStoredJson(storageKey(CUSTOMER_STORAGE_KEYS.NOTIFICATIONS), notifications);
  }, [notifications, storageKey]);

  // Loaders from Backend API (with in-flight deduplication & short TTL cache)
  const location = useLocation();
  const pathname = location?.pathname || '/customer/dashboard';
  const domainCacheRef = useRef({ loadedAt: {}, inFlight: {} });
  const DOMAIN_CACHE_TTL_MS = 45000;

  const runDeduped = useCallback(async (domainKey, fetcher, options = {}) => {
    const force = Boolean(options && options.force === true);
    const ttlMs = typeof options?.ttlMs === 'number' ? options.ttlMs : DOMAIN_CACHE_TTL_MS;
    const cache = domainCacheRef.current;

    if (cache.inFlight[domainKey]) {
      return cache.inFlight[domainKey];
    }

    if (!force) {
      const lastLoaded = cache.loadedAt[domainKey];
      if (lastLoaded && Date.now() - lastLoaded < ttlMs) {
        return null;
      }
    }

    const promise = (async () => {
      try {
        const res = await fetcher();
        if (res !== false) {
          cache.loadedAt[domainKey] = Date.now();
        }
        return res;
      } finally {
        if (cache.inFlight[domainKey] === promise) {
          delete cache.inFlight[domainKey];
        }
      }
    })();

    cache.inFlight[domainKey] = promise;
    return promise;
  }, []);

  const userRef = useRef(user);
  userRef.current = user;
  const profileCustomerIdRef = useRef(profile.customerId);
  profileCustomerIdRef.current = profile.customerId;

  const refreshProfile = useCallback(
    (options = {}) => {
      const currentUser = userRef.current;
      if (!token || (currentUser?.role && currentUser.role !== 'customer')) return Promise.resolve(null);
      return runDeduped(
        'profile',
        async () => {
          try {
            const dto = await fetchCustomerProfile();
            if (dto && typeof dto === 'object') {
              setProfile((prev) => mapCustomerDtoToProfile(dto, prev, userRef.current));
              if (dto.mobileNumber) {
                updateUserMobile(dto.mobileNumber);
              }
              return dto;
            }
            return null;
          } catch {
            return false;
          }
        },
        options
      );
    },
    [token, updateUserMobile, runDeduped]
  );

  const loadMarketplaceData = useCallback(
    (options = {}) =>
      runDeduped(
        'marketplace',
        async () => {
          setMarketplaceLoading(true);
          setMarketplaceError('');
          try {
            const [catsRes, prodsRes] = await Promise.allSettled([
              fetchMarketplaceCategories(),
              fetchMarketplaceProducts({ page: 1, pageSize: 100 }),
            ]);

            if (catsRes.status === 'fulfilled' && Array.isArray(catsRes.value) && catsRes.value.length > 0) {
              const mappedCats = catsRes.value.map(mapBackendCategoryToUiCategory).filter(Boolean);
              const mergedCats = [...mappedCats];
              CATEGORY_CATALOG.forEach((cat) => {
                if (!mergedCats.some((c) => c.name.toLowerCase() === cat.name.toLowerCase())) {
                  mergedCats.push(cat);
                }
              });
              setCategories(mergedCats);
            }

            if (prodsRes.status === 'fulfilled') {
              const rawItems = prodsRes.value?.items;
              if (Array.isArray(rawItems)) {
                const mappedProds = rawItems.map(mapBackendProductToUiProduct).filter(Boolean);
                setProducts(mappedProds);
              }
              return true;
            } else if (prodsRes.status === 'rejected') {
              const errMsg = prodsRes.reason?.message || 'Failed to load marketplace products.';
              setMarketplaceError(errMsg);
              if (!token) {
                setProducts(normalizeInitialProducts(INITIAL_PRODUCTS));
              }
              return false;
            }
            return true;
          } catch (e) {
            setMarketplaceError(e?.message || 'Failed to load marketplace products.');
            if (!token) {
              setProducts(normalizeInitialProducts(INITIAL_PRODUCTS));
            }
            return false;
          } finally {
            setMarketplaceLoading(false);
          }
        },
        options
      ),
    [token, runDeduped]
  );

  const loadCart = useCallback(
    (options = {}) => {
      if (!token) return Promise.resolve(null);
      return runDeduped(
        'cart',
        async () => {
          setCartLoading(true);
          setCartError('');
          try {
            const [vendorResult, farmerResult] = await Promise.allSettled([
              fetchCustomerCart(),
              customerFarmerCartService.getFarmerCart(),
            ]);
            const res = vendorResult.status === 'fulfilled' ? vendorResult.value : null;
            if (vendorResult.status === 'rejected') {
              throw vendorResult.reason;
            }
            const farmerCartFailed = farmerResult.status === 'rejected';
            const rawItems = Array.isArray(res?.items) ? res.items : [];
            const farmerRawItems =
              farmerResult.status === 'fulfilled' && Array.isArray(farmerResult.value?.data?.items)
                ? farmerResult.value.data.items
                : [];
            const mappedFarmerCart = farmerRawItems.map((item) => {
              const cartKey = buildCompositeProductKey('Farmer', item.productId);
              return {
                cartItemId: `farmer-${item.productId}`,
                cartKey,
                sellerType: 'Farmer',
                sellerId: item.sellerId,
                sellerProductId: item.productId,
                productId: item.productId,
                quantity: item.quantity,
                product: {
                  id: item.productId,
                  sellerProductId: item.productId,
                  sellerType: 'Farmer',
                  productKey: cartKey,
                  name: item.productName,
                  category: 'Farmer Direct',
                  price: item.pricePerUnit,
                  unit: item.unit,
                  availableQuantity: item.availableQuantity ?? 0,
                  stockStatus: (item.availableQuantity ?? 0) > 0 ? 'In Stock' : 'Out of Stock',
                  sellerName: item.sellerName || 'Verified Farmer',
                  sellerId: item.sellerId,
                  location: '',
                  image: resolveProductImage({ name: item.productName, category: 'Farmer Direct' }),
                },
              };
            });
            const mappedCart = rawItems.map((item) => {
              const sellerType = normalizeSellerType(item.sellerType, item.sellerCategory);
              const sellerProductId = item.sellerProductId ?? item.productId;
              const cartKey = buildCompositeProductKey(sellerType, sellerProductId);
              return {
                cartItemId: item.cartItemId,
                cartKey,
                sellerType,
                sellerProductId,
                productId: item.productId,
                quantity: item.quantity,
                product: {
                  id: item.productId ?? sellerProductId,
                  sellerProductId,
                  sellerType,
                  productKey: cartKey,
                  name: item.productName,
                  category: item.category,
                  price: item.unitPrice,
                  unit: item.unit,
                  availableQuantity: item.availableStock ?? item.availableQuantity ?? 0,
                  stockStatus: item.stockStatus,
                  sellerName: item.sellerName || item.vendorBusinessName || `Verified ${sellerType}`,
                  vendorId: item.vendorId,
                  location: item.location || '',
                  image: resolveProductImage({
                    imageUrl: item.imageUrl,
                    name: item.productName,
                    category: item.category,
                  }),
                },
              };
            });
            setCart((prev) => {
              const existingFarmerItems = farmerCartFailed
                ? prev.filter((item) => item.sellerType === 'Farmer')
                : [];
              const existingMiddlemanItems = prev.filter((item) => item.sellerType === 'Middleman');
              return [
                ...mappedCart,
                ...(farmerCartFailed ? existingFarmerItems : mappedFarmerCart),
                ...existingMiddlemanItems,
              ];
            });
            setCartLoaded(true);
            if (farmerCartFailed) {
              setCartError(farmerResult.reason?.message || 'Failed to load Farmer cart items.');
              return false;
            }
            return true;
          } catch (e) {
            setCartError(e?.message || 'Failed to load shopping cart.');
            return false;
          } finally {
            setCartLoading(false);
          }
        },
        options
      );
    },
    [token, runDeduped]
  );

  const loadOrders = useCallback(
    (options = {}) => {
      if (!token) return Promise.resolve(null);
      return runDeduped(
        'orders',
        async () => {
          setOrdersLoading(true);
          setOrdersError('');
          try {
            const pageSize = 50;
            const firstPage = await fetchCustomerOrders({ page: 1, pageSize });
            const allOrderDtos = Array.isArray(firstPage?.items) ? [...firstPage.items] : [];
            const reportedTotalPages = Number(firstPage?.totalPages ?? firstPage?.TotalPages);
            const reportedTotalCount = Number(firstPage?.totalCount ?? firstPage?.TotalCount);
            const totalPages = Number.isFinite(reportedTotalPages) && reportedTotalPages > 0
              ? reportedTotalPages
              : Number.isFinite(reportedTotalCount) && reportedTotalCount > 0
              ? Math.ceil(reportedTotalCount / pageSize)
              : null;

            if (totalPages) {
              for (let page = 2; page <= totalPages; page += 1) {
                const result = await fetchCustomerOrders({ page, pageSize });
                if (!Array.isArray(result?.items) || result.items.length === 0) break;
                allOrderDtos.push(...result.items);
              }
            } else {
              let page = 2;
              let previousPageSize = allOrderDtos.length;
              while (previousPageSize === pageSize) {
                const result = await fetchCustomerOrders({ page, pageSize });
                const nextItems = Array.isArray(result?.items) ? result.items : [];
                if (nextItems.length === 0) break;
                allOrderDtos.push(...nextItems);
                previousPageSize = nextItems.length;
                page += 1;
              }
            }

            const seenOrderIds = new Set();
            const mapped = allOrderDtos
              .map(mapBackendOrderToUiOrder)
              .filter(Boolean)
              .filter((order) => {
                const key = String(order.orderId || order.id || order.transactionId || '');
                if (!key || seenOrderIds.has(key)) return false;
                seenOrderIds.add(key);
                return true;
              });
            setOrders(mapped);
            return true;
          } catch (e) {
            setOrdersError(e?.message || 'Failed to load customer orders.');
            return false;
          } finally {
            setOrdersLoading(false);
          }
        },
        options
      );
    },
    [token, runDeduped]
  );

  const loadPurchases = useCallback(
    (options = {}) => {
      if (!token) return Promise.resolve(null);
      return runDeduped(
        'purchases',
        async () => {
          try {
            const res = await fetchCustomerPurchases({ page: 1, pageSize: 50 });
            if (res?.items && Array.isArray(res.items)) {
              const mapped = res.items.map(mapBackendPurchaseToUiPurchase).filter(Boolean);
              setPurchaseHistory(mapped);
            }
            return true;
          } catch (e) {
            console.warn('Purchases fetch notice:', e);
            return false;
          }
        },
        options
      );
    },
    [token, runDeduped]
  );

  const loadConfirmations = useCallback(
    (options = {}) => {
      if (!token) return Promise.resolve(null);
      return runDeduped(
        'confirmations',
        async () => {
          try {
            const res = await fetchCustomerConfirmations({ page: 1, pageSize: 50 });
            if (res?.items && Array.isArray(res.items)) {
              const mapped = res.items
                .map((item) => mapBackendConfirmationToUiConfirmation(item, profileCustomerIdRef.current))
                .filter(Boolean);
              setConfirmations((prev) => {
                const prevOtpMap = new Map(
                  prev
                    .filter(
                      (c) =>
                        (c.otpStatus === 'Pending' || c.otpStatus === 'Sent') &&
                        (c.activeOtpCode || c.demoOtpCode)
                    )
                    .map((c) => [c.id, c.activeOtpCode || c.demoOtpCode])
                );
                return mapped.map((item) => {
                  const isActiveStatus = item.otpStatus === 'Pending' || item.otpStatus === 'Sent';
                  const isUnexpired = !item.expiresAt || item.expirySecondsRemaining > 0;
                  if (!isActiveStatus || !isUnexpired) {
                    return {
                      ...item,
                      activeOtpCode: '',
                      demoOtpCode: '',
                    };
                  }
                  const resolvedOtp = item.activeOtpCode || item.demoOtpCode || prevOtpMap.get(item.id) || '';
                  return {
                    ...item,
                    activeOtpCode: resolvedOtp,
                    demoOtpCode: resolvedOtp,
                  };
                });
              });
            }
            return true;
          } catch (e) {
            console.warn('Confirmations fetch notice:', e);
            return false;
          }
        },
        options
      );
    },
    [token, runDeduped]
  );

  const loadNotifications = useCallback(
    (options = {}) => {
      if (!token) return Promise.resolve(null);
      return runDeduped(
        'notifications',
        async () => {
          try {
            const res = await fetchCustomerNotifications({ page: 1, pageSize: 50 });
            if (res?.items && Array.isArray(res.items)) {
              const mapped = res.items.map(mapBackendNotificationToUiNotification).filter(Boolean);
              setNotifications(mapped);
            }
            return true;
          } catch (e) {
            console.warn('Notifications fetch notice:', e);
            return false;
          }
        },
        options
      );
    },
    [token, runDeduped]
  );

  const loadDashboard = useCallback(
    (options = {}) => {
      if (!token) return Promise.resolve(null);
      return runDeduped(
        'dashboard',
        async () => {
          try {
            const data = await fetchCustomerDashboardSummary();
            if (data && typeof data === 'object') {
              setDashboardMetrics(data);
            }
            return data || true;
          } catch (e) {
            console.warn('Dashboard summary fetch notice:', e);
            return false;
          }
        },
        options
      );
    },
    [token, runDeduped]
  );

  // Route-scoped incremental loading: load only the data required for the active Customer page
  useEffect(() => {
    if (!token || user?.role !== 'customer') {
      loadMarketplaceData();
      return;
    }

    // Lightweight summary (1 single SQL round-trip) populates all Dashboard KPIs & sidebar/navbar badges
    loadDashboard();

    if (pathname.startsWith('/customer/products') || pathname.startsWith('/customer/categories')) {
      loadMarketplaceData();
      if ((dashboardMetrics?.cartItemCount ?? 0) > 0) {
        loadCart();
      }
      return;
    }

    if (pathname.startsWith('/customer/cart')) {
      loadCart();
      refreshProfile();
      return;
    }

    if (pathname.startsWith('/customer/orders')) {
      loadOrders();
      return;
    }

    if (pathname.startsWith('/customer/purchase-history')) {
      loadPurchases();
      return;
    }

    if (pathname.startsWith('/customer/confirmations')) {
      loadConfirmations();
      if (!profileCustomerIdRef.current) {
        refreshProfile();
      }
      return;
    }

    if (pathname.startsWith('/customer/notifications')) {
      loadNotifications();
      return;
    }

    if (pathname.startsWith('/customer/profile')) {
      refreshProfile();
      return;
    }

    // Default (/customer/dashboard): summary + marketplace + recent orders in parallel
    Promise.all([loadMarketplaceData(), loadOrders()]);
  }, [
    pathname,
    token,
    user?.role,
    authKey,
    dashboardMetrics?.cartItemCount,
    refreshProfile,
    loadMarketplaceData,
    loadCart,
    loadOrders,
    loadPurchases,
    loadConfirmations,
    loadNotifications,
    loadDashboard,
  ]);

  // Cart enriched with product records using composite (sellerType, sellerProductId) identity
  const cartItems = useMemo(() => {
    return cart
      .map((entry) => {
        const entrySellerType = normalizeSellerType(entry.sellerType, entry.product?.sellerCategory);
        const entryProductId = entry.sellerProductId ?? entry.productId;
        const entryKey = entry.cartKey || buildCompositeProductKey(entrySellerType, entryProductId);
        const product =
          products.find(
            (p) =>
              (p.productKey && p.productKey === entryKey) ||
              (normalizeSellerType(p.sellerType, p.sellerCategory) === entrySellerType &&
                String(p.sellerProductId ?? p.id) === String(entryProductId))
          ) || entry.product;
        if (!product) return null;
        const availQty = Number.isFinite(Number(product.availableQuantity))
          ? Math.max(0, Number(product.availableQuantity))
          : 0;
        const safeQty = availQty > 0
          ? Math.max(1, Math.min(Number(entry.quantity) || 1, availQty))
          : Math.max(1, Number(entry.quantity) || 1);
        return {
          cartItemId: entry.cartItemId,
          cartKey: entryKey,
          sellerType: entrySellerType,
          sellerProductId: entryProductId,
          productId: product.id,
          quantity: safeQty,
          product: {
            ...product,
            sellerType: product.sellerType || entrySellerType,
            sellerName: product.sellerName || `Verified ${entrySellerType}`,
          },
          lineTotal: safeQty * product.price,
        };
      })
      .filter(Boolean);
  }, [cart, products]);

  const cartItemCount = cartLoaded
    ? cartItems.length
    : (dashboardMetrics?.cartItemCount ?? cartItems.length);
  const cartTotalUnits = useMemo(
    () => cartItems.reduce((sum, item) => sum + item.quantity, 0),
    [cartItems]
  );
  const cartSubtotal = useMemo(
    () => cartItems.reduce((sum, item) => sum + item.lineTotal, 0),
    [cartItems]
  );

  // Derived / Live Customer KPI Metrics
  const metrics = useMemo(() => {
    if (dashboardMetrics && typeof dashboardMetrics === 'object') {
      return {
        totalOrders: dashboardMetrics.totalOrders ?? orders.length,
        activeOrders:
          dashboardMetrics.activeOrders ??
          orders.filter((o) => ACTIVE_CUSTOMER_ORDER_STATUSES.has(o.orderStatus)).length,
        completedOrders:
          dashboardMetrics.completedOrders ??
          orders.filter((o) => o.orderStatus === 'Completed').length,
        totalPurchaseValue:
          dashboardMetrics.totalPurchaseValue ??
          purchaseHistory.reduce((sum, row) => sum + (Number(row.totalAmount) || 0), 0),
        pendingConfirmations:
          dashboardMetrics.pendingConfirmations ??
          confirmations.filter((c) => c.otpStatus === 'Pending' || c.otpStatus === 'Sent').length,
        unreadNotifications:
          dashboardMetrics.unreadNotifications ??
          notifications.filter((n) => !n.isRead).length,
      };
    }

    const totalOrders = orders.length;
    const activeOrders = orders.filter((o) => ACTIVE_CUSTOMER_ORDER_STATUSES.has(o.orderStatus)).length;
    const completedOrders = orders.filter((o) => o.orderStatus === 'Completed').length;
    const totalPurchaseValue = purchaseHistory.reduce(
      (sum, row) => sum + (Number(row.totalAmount) || 0),
      0
    );
    const pendingConfirmations = confirmations.filter(
      (c) => c.otpStatus === 'Pending' || c.otpStatus === 'Sent'
    ).length;
    const unreadNotifications = notifications.filter((n) => !n.isRead).length;

    return {
      totalOrders,
      activeOrders,
      completedOrders,
      totalPurchaseValue,
      pendingConfirmations,
      unreadNotifications,
    };
  }, [dashboardMetrics, orders, purchaseHistory, confirmations, notifications]);

  // Cart operations (composite sellerType + sellerProductId identity)
  const addToCart = useCallback(
    async (productOrId, requestedQty = 1, explicitSellerType = null) => {
      const isObj = productOrId && typeof productOrId === 'object';
      const targetId = isObj ? (productOrId.sellerProductId ?? productOrId.id) : productOrId;
      const targetSellerType = isObj
        ? normalizeSellerType(productOrId.sellerType, productOrId.sellerCategory)
        : explicitSellerType
        ? normalizeSellerType(explicitSellerType)
        : null;
      const numericProductId = Number(targetId);

      const product = isObj
        ? productOrId
        : products.find((p) => {
            if (targetSellerType) {
              return (
                normalizeSellerType(p.sellerType, p.sellerCategory) === targetSellerType &&
                (Number(p.sellerProductId ?? p.id) === numericProductId || String(p.id) === String(targetId))
              );
            }
            return Number(p.id) === numericProductId || p.id === targetId;
          });

      if (!product || product.availableQuantity <= 0) {
        toast.error('This product is currently out of stock.');
        return false;
      }

      const resolvedSellerType = normalizeSellerType(product.sellerType, product.sellerCategory);
      const resolvedProductId = product.sellerProductId ?? product.id;
      const resolvedCartKey = buildCompositeProductKey(resolvedSellerType, resolvedProductId);
      const qtyToAdd = Math.max(1, Number(requestedQty) || 1);

      // Reset pending checkout idempotency key when cart mutates
      checkoutIdempotencyKeyRef.current = '';
      setCartError('');

      if (token) {
        if (resolvedSellerType === 'Farmer') {
          if (!isNaN(Number(resolvedProductId)) && Number(resolvedProductId) > 0) {
            try {
              await customerFarmerCartService.addFarmerCartItem(Number(resolvedProductId), qtyToAdd);
              await Promise.allSettled([
                loadCart({ force: true }),
                loadDashboard({ force: true }),
              ]);
              toast.success(`Added ${qtyToAdd} ${product.unit} of ${product.name} to Farmer Cart.`);
              return true;
            } catch (err) {
              const errMsg = err?.message || 'Failed to add Farmer product to cart.';
              setCartError(errMsg);
              toast.error(errMsg);
              return false;
            }
          }
          return false;
        }
        if (resolvedSellerType === 'Middleman') {
          const avail = Number(product.availableQuantity) || 0;
          const mmSellerId = product.middlemanUserId ?? product.sellerId ?? null;
          const existingMm = cart.find(
            (item) =>
              item.cartKey === resolvedCartKey ||
              (item.sellerType === 'Middleman' && String(item.sellerProductId ?? item.productId) === String(resolvedProductId))
          );
          const nextCombinedQty = (existingMm?.quantity || 0) + qtyToAdd;
          if (avail <= 0 || nextCombinedQty > avail) {
            const msg = `Insufficient available stock. Only ${avail} ${product.unit || 'Quintal'} are available.`;
            setCartError(msg);
            toast.error(msg);
            return false;
          }
          setCart((prev) => {
            if (existingMm) {
              return prev.map((item) =>
                item.cartKey === resolvedCartKey ||
                (item.sellerType === 'Middleman' && String(item.sellerProductId ?? item.productId) === String(resolvedProductId))
                  ? { ...item, sellerId: mmSellerId ?? item.sellerId, quantity: nextCombinedQty, product }
                  : item
              );
            }
            return [
              ...prev,
              {
                cartItemId: `middleman-${resolvedProductId}`,
                cartKey: resolvedCartKey,
                sellerType: 'Middleman',
                sellerId: mmSellerId,
                sellerProductId: resolvedProductId,
                productId: resolvedProductId,
                quantity: qtyToAdd,
                product,
              },
            ];
          });
          setCartLoaded(true);
          toast.success(`Added ${qtyToAdd} ${product.unit} of ${product.name} to My Cart.`);
          return true;
        }
        if (resolvedSellerType !== 'Vendor') {
          const msg = `${resolvedSellerType} cart integration is not supported.`;
          setCartError(msg);
          toast.error(msg);
          return false;
        }
        if (!isNaN(Number(resolvedProductId)) && Number(resolvedProductId) > 0) {
          try {
            await addToCustomerCartApi(Number(resolvedProductId), qtyToAdd);
            await Promise.allSettled([
              loadCart({ force: true }),
              loadDashboard({ force: true }),
            ]);
            toast.success(`Added ${qtyToAdd} ${product.unit} of ${product.name} to My Cart.`);
            return true;
          } catch (err) {
            const errMsg = err?.message || 'Failed to add product to cart.';
            setCartError(errMsg);
            toast.error(errMsg);
            return false;
          }
        }
      }

      // Unauthenticated preview mode only
      setCart((prev) => {
        const existing = prev.find(
          (item) =>
            (item.cartKey && item.cartKey === resolvedCartKey) ||
            (normalizeSellerType(item.sellerType, item.product?.sellerCategory) === resolvedSellerType &&
              String(item.sellerProductId ?? item.productId) === String(resolvedProductId))
        );
        if (existing) {
          const nextQty = Math.min(existing.quantity + qtyToAdd, product.availableQuantity);
          return prev.map((item) =>
            (item.cartKey && item.cartKey === resolvedCartKey) ||
            (normalizeSellerType(item.sellerType, item.product?.sellerCategory) === resolvedSellerType &&
              String(item.sellerProductId ?? item.productId) === String(resolvedProductId))
              ? { ...item, quantity: nextQty }
              : item
          );
        }
        return [
          ...prev,
          {
            cartKey: resolvedCartKey,
            sellerType: resolvedSellerType,
            sellerProductId: resolvedProductId,
            productId: resolvedProductId,
            quantity: Math.min(qtyToAdd, product.availableQuantity),
            product,
          },
        ];
      });

      toast.success(`Added ${qtyToAdd} ${product.unit} of ${product.name} to My Cart (Preview).`);
      return true;
    },
    [products, cart, token, loadCart, loadDashboard]
  );

  const updateCartQuantity = useCallback(
    async (cartKeyOrProductId, nextQty) => {
      const existingCartEntry = cart.find(
        (item) =>
          item.cartKey === cartKeyOrProductId ||
          String(item.cartItemId) === String(cartKeyOrProductId) ||
          String(item.productId) === String(cartKeyOrProductId)
      );
      if (!existingCartEntry) return;

      const entrySellerType = normalizeSellerType(existingCartEntry.sellerType, existingCartEntry.product?.sellerCategory);
      const entryProductId = existingCartEntry.sellerProductId ?? existingCartEntry.productId;
      const product =
        products.find(
          (p) =>
            (p.productKey && p.productKey === existingCartEntry.cartKey) ||
            (normalizeSellerType(p.sellerType, p.sellerCategory) === entrySellerType &&
              String(p.sellerProductId ?? p.id) === String(entryProductId))
        ) || existingCartEntry.product;

      if (!product) return;
      const reqQtyNum = Number(nextQty) || 0;
      if (reqQtyNum <= 0) {
        toast.error('Order quantity must be greater than zero.');
        return;
      }
      if (product.availableQuantity > 0 && reqQtyNum > product.availableQuantity) {
        const msg = `Insufficient available stock. Only ${product.availableQuantity} ${product.unit || 'Unit'} are available.`;
        setCartError(msg);
        toast.error(msg);
        return;
      }
      const clamped = Math.max(1, Math.min(reqQtyNum, Math.max(1, product.availableQuantity)));

      checkoutIdempotencyKeyRef.current = '';
      setCartError('');

      if (existingCartEntry?.sellerType === 'Middleman') {
        setCart((prev) =>
          prev.map((item) =>
            item.cartKey === existingCartEntry.cartKey ? { ...item, quantity: clamped } : item
          )
        );
        return;
      }

      if (token && existingCartEntry?.sellerType === 'Farmer') {
        try {
          await customerFarmerCartService.updateFarmerCartQuantity(Number(existingCartEntry.productId), clamped);
          await Promise.allSettled([
            loadCart({ force: true }),
            loadDashboard({ force: true }),
          ]);
          return;
        } catch (err) {
          const errMsg = err?.response?.data?.message || err?.message || 'Failed to update Farmer cart item quantity.';
          setCartError(errMsg);
          toast.error(errMsg);
          return;
        }
      }

      if (token && existingCartEntry?.cartItemId) {
        try {
          await updateCustomerCartItemApi(existingCartEntry.cartItemId, clamped);
          await loadCart({ force: true });
          return;
        } catch (err) {
          const errMsg = err?.message || 'Failed to update cart item quantity.';
          setCartError(errMsg);
          toast.error(errMsg);
          return;
        }
      }

      if (token) return;

      setCart((prev) =>
        prev.map((item) =>
          (item.cartKey && item.cartKey === existingCartEntry.cartKey) ||
          String(item.productId) === String(cartKeyOrProductId)
            ? { ...item, quantity: clamped }
            : item
        )
      );
    },
    [products, cart, token, loadCart, loadDashboard]
  );

  const removeFromCart = useCallback(
    async (cartKeyOrProductId) => {
      const existingCartEntry = cart.find(
        (item) =>
          item.cartKey === cartKeyOrProductId ||
          String(item.cartItemId) === String(cartKeyOrProductId) ||
          String(item.productId) === String(cartKeyOrProductId)
      );
      if (!existingCartEntry) return;

      checkoutIdempotencyKeyRef.current = '';
      setCartError('');

      if (existingCartEntry?.sellerType === 'Middleman') {
        setCart((prev) => prev.filter((item) => item.cartKey !== existingCartEntry.cartKey));
        toast.info('Removed Middleman item from My Cart.');
        return;
      }

      if (token && existingCartEntry?.sellerType === 'Farmer') {
        const lockKey = existingCartEntry.cartKey || `Farmer:${existingCartEntry.productId}`;
        if (removingCartKeysRef.current.has(lockKey)) return;
        removingCartKeysRef.current.add(lockKey);
        try {
          await customerFarmerCartService.removeFarmerCartItem(Number(existingCartEntry.productId));
          setCart((prev) => prev.filter((item) => item.cartKey !== existingCartEntry.cartKey));
          loadDashboard({ force: true }).catch(() => {});
          toast.info('Removed Farmer item from My Cart.');
          return;
        } catch (err) {
          const errMsg = err?.message || 'Failed to remove Farmer item from cart.';
          setCartError(errMsg);
          toast.error(errMsg);
          return;
        } finally {
          removingCartKeysRef.current.delete(lockKey);
        }
      }

      if (token && existingCartEntry?.cartItemId) {
        try {
          await removeCustomerCartItemApi(existingCartEntry.cartItemId);
          await Promise.allSettled([
            loadCart({ force: true }),
            loadDashboard({ force: true }),
          ]);
          toast.info('Removed item from My Cart.');
          return;
        } catch (err) {
          const errMsg = err?.message || 'Failed to remove item from cart.';
          setCartError(errMsg);
          toast.error(errMsg);
          return;
        }
      }

      if (token) return;

      setCart((prev) =>
        prev.filter(
          (item) =>
            !(
              (item.cartKey && existingCartEntry.cartKey && item.cartKey === existingCartEntry.cartKey) ||
              String(item.productId) === String(cartKeyOrProductId)
            )
        )
      );
      toast.info('Removed item from My Cart.');
    },
    [cart, token, loadCart, loadDashboard]
  );

  const clearCart = useCallback(async () => {
    checkoutIdempotencyKeyRef.current = '';
    setCartError('');
    if (token) {
      const hasVendor = cart.some((item) => item.sellerType === 'Vendor' || (!item.sellerType && item.cartItemId));
      const hasFarmer = cart.some((item) => item.sellerType === 'Farmer');
      setCart((prev) => prev.filter((item) => item.sellerType !== 'Middleman'));
      const [vendorClear, farmerClear] = await Promise.allSettled([
        hasVendor ? clearCustomerCartApi() : Promise.resolve(),
        hasFarmer ? customerFarmerCartService.clearFarmerCart() : Promise.resolve(),
      ]);
      const errors = [];
      if (vendorClear.status === 'rejected') {
        errors.push(vendorClear.reason?.message || 'Failed to clear Vendor cart.');
      }
      if (farmerClear.status === 'rejected') {
        errors.push(farmerClear.reason?.message || 'Failed to clear Farmer cart.');
      }
      await Promise.allSettled([
        loadCart({ force: true }),
        loadDashboard({ force: true }),
      ]);
      if (errors.length > 0) {
        const errMsg = errors.join(' ');
        setCartError(errMsg);
        toast.error(errMsg);
      }
      return;
    }
    setCart([]);
  }, [cart, token, loadCart, loadDashboard]);

  // Place order from My Cart (Real backend checkout only — never fabricate orders or OTPs)
  // In-flight deduplication only (no 45s return-null TTL cache, which wiped Farmer payment options on modal reopen/StrictMode).
  const paymentOptionsInFlightRef = useRef({});
  const loadCartPaymentOptions = useCallback(
    (vendorIds = [], farmerIds = [], middlemanIds = []) => {
      const sortedVendorKey = Array.from(
        new Set((vendorIds || []).map((id) => Number(id)).filter((id) => Number.isFinite(id) && id > 0))
      )
        .sort((a, b) => a - b)
        .join(',');
      const sortedFarmerKey = Array.from(
        new Set((farmerIds || []).map((id) => Number(id)).filter((id) => Number.isFinite(id) && id > 0))
      )
        .sort((a, b) => a - b)
        .join(',');
      const sortedMiddlemanKey = Array.from(
        new Set((middlemanIds || []).map((id) => Number(id)).filter((id) => Number.isFinite(id) && id > 0))
      )
        .sort((a, b) => a - b)
        .join(',');
      const sortedKey = `${sortedVendorKey}|${sortedFarmerKey}|${sortedMiddlemanKey}`;
      if (!token || (!sortedVendorKey && !sortedFarmerKey && !sortedMiddlemanKey)) {
        return Promise.resolve({ available: false, vendors: {}, farmers: {}, middlemen: {}, errorMessage: '' });
      }
      if (paymentOptionsInFlightRef.current[sortedKey]) {
        return paymentOptionsInFlightRef.current[sortedKey];
      }
      const promise = fetchCustomerCartPaymentOptions(vendorIds, farmerIds, middlemanIds).finally(() => {
        if (paymentOptionsInFlightRef.current[sortedKey] === promise) {
          delete paymentOptionsInFlightRef.current[sortedKey];
        }
      });
      paymentOptionsInFlightRef.current[sortedKey] = promise;
      return promise;
    },
    [token]
  );

  const submitOrderPaymentReference = useCallback(
    async (
      orderId,
      { paymentMethod, amount, transactionReference, transactionDate, clientRequestId } = {}
    ) => {
      if (!token) {
        const msg = 'Please sign in as a Customer to submit a payment reference.';
        toast.error(msg);
        return { success: false, status: 401, message: msg, uncertain: false };
      }
      try {
        const res = await submitCustomerOrderPaymentReferenceApi(orderId, {
          paymentMethod,
          amount,
          transactionReference,
          transactionDate,
          clientRequestId,
        });
        try {
          await loadOrders({ force: true });
        } catch {
          // Do not misreport a successful payment submission if list refresh fails
        }
        const msg = 'Payment reference submitted successfully. Awaiting seller verification.';
        toast.success(msg);
        return { success: true, status: 200, data: res, message: msg, uncertain: false };
      } catch (err) {
        const msg = err?.message || 'Failed to submit payment reference.';
        toast.error(msg);
        return {
          success: false,
          status: err?.status ?? null,
          message: msg,
          uncertain: Boolean(err?.isUncertain),
          isUnavailable: Boolean(err?.isUnavailable),
          isNetworkError: Boolean(err?.isNetworkError),
        };
      }
    },
    [token, loadOrders]
  );

  const placeOrdersFromCart = useCallback(
    async (deliveryAddressObj, vendorPayments = null) => {
      if (cartItems.length === 0) return { success: false, error: 'Your cart is empty.', orders: [] };
      const hasFarmerItems = cartItems.some((item) => item.sellerType === 'Farmer');
      const hasMiddlemanItems = cartItems.some((item) => item.sellerType === 'Middleman');
      const hasVendorItems = cartItems.some((item) => item.sellerType === 'Vendor');
      const middlemanCheckoutItems = cartItems
        .filter((item) => item.sellerType === 'Middleman')
        .map((item) => ({
          middlemanInventoryId: Number(
            item.product?.middlemanInventoryId ?? item.sellerProductId ?? item.productId
          ),
          quantity: Number(item.quantity),
        }))
        .filter((item) => item.middlemanInventoryId > 0 && item.quantity > 0);
      setCheckoutError('');

      if (!token) {
        const msg = 'Please sign in as a Customer to submit an order.';
        setCheckoutError(msg);
        toast.error(msg);
        return { success: false, error: msg, orders: [] };
      }

      const formattedAddress = deliveryAddressObj
        ? `${deliveryAddressObj.addressLine || ''}, ${deliveryAddressObj.district || ''}, ${deliveryAddressObj.state || ''} - ${deliveryAddressObj.pinCode || ''}`.replace(/^[\s,]+|[\s,]+$/g, '')
        : `${profile.address || ''}, ${profile.district || ''}, ${profile.state || ''} - ${profile.pinCode || ''}`.replace(/^[\s,]+|[\s,]+$/g, '');

      if (!checkoutIdempotencyKeyRef.current) {
        checkoutIdempotencyKeyRef.current =
          typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function'
            ? crypto.randomUUID()
            : `IDEM-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
      }

      const isMixedCart = [hasFarmerItems, hasVendorItems, hasMiddlemanItems].filter(Boolean).length > 1;
      const rawVendorPayments = Array.isArray(vendorPayments)
        ? vendorPayments
        : vendorPayments && typeof vendorPayments === 'object'
          ? Object.values(vendorPayments)
          : [];
      const sanitizedVendorPayments = rawVendorPayments.map((vp) => {
        const numericVendorId = Number(vp?.vendorId);
        const numericAmount =
          vp?.paymentAmount !== '' && vp?.paymentAmount != null
            ? Number(vp.paymentAmount)
            : NaN;
        const base = {
          vendorId: Number.isFinite(numericVendorId) && numericVendorId > 0 ? numericVendorId : null,
          sellerName: vp?.sellerName ? String(vp.sellerName).trim() : null,
          paymentMode: vp?.paymentMode ? String(vp.paymentMode).trim() : null,
          paymentMethod: vp?.paymentMethod ? String(vp.paymentMethod).trim() : 'COD',
          paymentAmount: Number.isFinite(numericAmount) && numericAmount > 0 ? numericAmount : null,
          transactionReference: vp?.transactionReference ? String(vp.transactionReference).trim() : null,
        };
        return isMixedCart
          ? { ...base, paymentMethod: 'COD', transactionReference: null }
          : base;
      });

      const resolvedPaymentTerms = isMixedCart
        ? 'Cash on Delivery'
        : sanitizedVendorPayments.length > 0
          ? sanitizedVendorPayments.every((vp) => vp.paymentMethod === 'COD')
            ? 'Cash on Delivery'
            : 'Per-Vendor Manual Payment'
          : 'Credit - 3 Working Days';

      setCheckoutLoading(true);
      try {
        const checkoutPayload = {
          deliveryAddressId: typeof deliveryAddressObj?.id === 'number' ? deliveryAddressObj.id : null,
          deliveryAddress: formattedAddress,
          paymentTerms: resolvedPaymentTerms,
          idempotencyKey: checkoutIdempotencyKeyRef.current,
          vendorPayments: sanitizedVendorPayments,
          ...(hasMiddlemanItems ? { middlemanItems: middlemanCheckoutItems } : {}),
        };

        const unifiedBody = await checkoutUnifiedCustomerCart(checkoutPayload);
        if (unifiedBody && unifiedBody.success === false) {
          throw new Error(unifiedBody.message || 'Checkout failed.');
        }
        const unifiedData = unifiedBody?.data || unifiedBody || {};
        const checkoutRes = {
          orders: Array.isArray(unifiedData.orders) ? unifiedData.orders : [],
          otpConfirmations: Array.isArray(unifiedData.otpConfirmations) ? unifiedData.otpConfirmations : [],
          totalOrdersCreated: Number(unifiedData.totalOrdersCreated) || (Array.isArray(unifiedData.orders) ? unifiedData.orders.length : 0),
        };

        if (checkoutRes && (checkoutRes.orders?.length > 0 || checkoutRes.totalOrdersCreated > 0)) {
          checkoutIdempotencyKeyRef.current = '';
          if (hasMiddlemanItems) {
            setCart((prev) => prev.filter((item) => item.sellerType !== 'Middleman'));
          }
          await Promise.allSettled([
            loadOrders({ force: true }),
            loadConfirmations({ force: true }),
            loadPurchases({ force: true }),
            loadNotifications({ force: true }),
            loadDashboard({ force: true }),
            loadCart({ force: true }),
          ]);

          const createdOrders = (checkoutRes.orders || [])
            .map((orderDto) => {
              const mapped = mapBackendOrderToUiOrder(orderDto);
              if (!mapped) return null;
              if (Array.isArray(sanitizedVendorPayments)) {
                const matchedSel = sanitizedVendorPayments.find(
                  (vp) =>
                    (vp.vendorId &&
                      ((orderDto.vendorId && Number(vp.vendorId) === Number(orderDto.vendorId)) ||
                        (orderDto.middlemanId && Number(vp.vendorId) === Number(orderDto.middlemanId)))) ||
                    (vp.sellerName && mapped.sellerName && vp.sellerName === mapped.sellerName)
                );
                if (matchedSel && !mapped.paymentMethod) {
                  return {
                    ...mapped,
                    paymentMethod: matchedSel.paymentMethod,
                    transactionReference: matchedSel.transactionReference || mapped.transactionReference,
                  };
                }
              }
              return mapped;
            })
            .filter(Boolean);
          const createdOtps = (checkoutRes.otpConfirmations || checkoutRes.otps || [])
            .map((o) => mapBackendConfirmationToUiConfirmation(o, profile.customerId))
            .filter(Boolean);

          if (createdOtps.length > 0) {
            setConfirmations((prev) => {
              const map = new Map();
              createdOtps.forEach((item) => map.set(item.id, item));
              prev.forEach((item) => {
                if (!map.has(item.id)) map.set(item.id, item);
              });
              return Array.from(map.values());
            });
          }

          toast.success(
            `${createdOrders.length || 1} order${createdOrders.length > 1 ? 's' : ''} created! Please confirm via OTP Confirmations.`
          );

          return { success: true, orders: createdOrders, otps: createdOtps };
        }

        const emptyMsg = 'Checkout did not return any created orders. Your cart has been preserved.';
        setCheckoutError(emptyMsg);
        toast.error(emptyMsg);
        return { success: false, error: emptyMsg, orders: [] };
      } catch (err) {
        const errMsg = err?.message || 'Checkout failed. Your cart has been preserved.';
        setCheckoutError(errMsg);
        toast.error(errMsg);
        return { success: false, error: errMsg, orders: [] };
      } finally {
        setCheckoutLoading(false);
      }
    },
    [cartItems, profile, token, loadOrders, loadConfirmations, loadPurchases, loadNotifications, loadDashboard, loadCart]
  );

  // OTP Verification (receiving party enforced + backend integration)
  const verifyOtpConfirmation = useCallback(
    async (otpId, enteredOtp) => {
      const target = confirmations.find(
        (c) => c.id === otpId || c.rawId === otpId || c.confirmationCode === otpId
      );
      if (!target) {
        return { success: false, message: 'Confirmation record not found.' };
      }

      if (
        target.receivingPartyRole !== 'Customer' ||
        (target.receivingPartyId && profile.customerId && target.receivingPartyId !== profile.customerId)
      ) {
        return {
          success: false,
          message: 'Authorization denied: Only the receiving customer may confirm this transaction.',
        };
      }

      if (target.otpStatus === 'Confirmed' || target.otpStatus === 'Verified') {
        return { success: true, message: 'Transaction Confirmed Successfully!' };
      }

      const cleaned = String(enteredOtp || '').trim();
      if (!/^\d{6}$/.test(cleaned)) {
        return {
          success: false,
          message: 'Please enter a valid 6-digit numeric OTP.',
        };
      }

      const authToken = token || getStoredAuthToken('Customer');
      const parsedNumericId =
        typeof target.id === 'number'
          ? target.id
          : parseInt(String(target.id || '').replace(/\D/g, ''), 10);
      const confirmationId =
        target.rawId ||
        (Number.isFinite(parsedNumericId) && parsedNumericId > 0 ? parsedNumericId : null) ||
        target.confirmationCode ||
        target.id;

      if (!authToken) {
        return {
          success: false,
          message: 'Authentication required to verify OTP.',
        };
      }

      if (confirmationId) {
        try {
          const res = await verifyCustomerOtpApi(confirmationId, cleaned);
          const verifiedItem = res?.data || res;

          setConfirmations((prev) =>
            prev.map((c) => {
              const cid = c.rawId || c.id;
              if (cid !== confirmationId && c.id !== target.id) return c;
              return {
                ...c,
                otpStatus: 'Confirmed',
                confirmedAt: verifiedItem?.confirmedAt || new Date().toISOString(),
              };
            })
          );

          // Invalidate cached domains so orders/purchases refresh on next view without blocking OTP UI
          delete domainCacheRef.current.loadedAt.orders;
          delete domainCacheRef.current.loadedAt.purchases;
          delete domainCacheRef.current.loadedAt.confirmations;
          delete domainCacheRef.current.loadedAt.dashboard;
          delete domainCacheRef.current.loadedAt.orders;
          delete domainCacheRef.current.loadedAt.purchases;

          void Promise.allSettled([
            loadConfirmations({ force: true }),
            loadDashboard({ force: true }),
            loadOrders({ force: true }),
            loadPurchases({ force: true }),
          ]);

          toast.success(res?.message || 'Transaction Confirmed Successfully!');
          return {
            success: true,
            message: res?.message || 'Transaction Confirmed Successfully!',
            subMessage: 'Your payment is expected to be credited within 3 working days.',
          };
        } catch (err) {
          await loadConfirmations({ force: true }).catch(() => {});
          return {
            success: false,
            message: err.message || 'OTP verification failed.',
          };
        }
      }

      return {
        success: false,
        message: 'Authentication required to verify OTP.',
      };
    },
    [confirmations, profile.customerId, token, loadConfirmations, loadDashboard, loadOrders, loadPurchases]
  );

  const expireOtpConfirmation = useCallback((otpId) => {
    const nowDisplay = dayjs().format('DD MMM YYYY, hh:mm A');
    setConfirmations((prev) =>
      prev.map((c) => {
        if (
          c.id !== otpId ||
          c.otpStatus === 'Confirmed' ||
          c.otpStatus === 'Verified' ||
          c.otpStatus === 'Rejected' ||
          c.otpStatus === 'Expired'
        ) {
          return c;
        }
        return {
          ...c,
          otpStatus: 'Expired',
          activeOtpCode: '',
          demoOtpCode: '',
          expirySecondsRemaining: 0,
          attemptHistory: [
            ...(c.attemptHistory || []),
            {
              timestamp: nowDisplay,
              status: 'Expired',
              note: 'OTP timer elapsed before verification. Use Resend OTP to generate a fresh code.',
            },
          ],
        };
      })
    );
  }, []);

  const resendOtpConfirmation = useCallback(
    async (otpId) => {
      const target = confirmations.find(
        (c) => c.id === otpId || c.rawId === otpId || c.confirmationCode === otpId
      );
      if (!target) return '';

      const authToken = token || getStoredAuthToken('Customer');
      const parsedNumericId =
        typeof target.id === 'number'
          ? target.id
          : parseInt(String(target.id || '').replace(/\D/g, ''), 10);
      const confirmationId =
        target.rawId ||
        (Number.isFinite(parsedNumericId) && parsedNumericId > 0 ? parsedNumericId : null) ||
        target.confirmationCode ||
        target.id;

      if (!authToken) {
        return {
          success: false,
          message: 'Authentication required to verify OTP.',
        };
      }

      if (confirmationId) {
        try {
          const res = await resendCustomerOtpApi(confirmationId);
          await loadConfirmations({ force: true });
          const newCode = res?.activeOtpCode || res?.demoOtpCode || res?.devOtp || res?.otp || '';
          if (newCode) {
            setConfirmations((prev) =>
              prev.map((c) =>
                c.id === target.id || c.rawId === confirmationId || c.confirmationCode === target.confirmationCode
                  ? {
                      ...c,
                      activeOtpCode: newCode,
                      demoOtpCode: newCode,
                      otpStatus: 'Pending',
                      expirySecondsRemaining: 600,
                    }
                  : c
              )
            );
          }
          toast.success(res?.message || 'Fresh OTP generated by server.');
          return newCode;
        } catch (err) {
          toast.error(err.message || 'Failed to resend OTP.');
          return '';
        }
      }

      toast.error('Authentication required to resend OTP.');
      return '';
    },
    [confirmations, token, loadConfirmations]
  );

  const rejectOtpConfirmation = useCallback(
    async (otpId, reason = 'Declined by customer') => {
      const target = confirmations.find(
        (c) => c.id === otpId || c.rawId === otpId || c.confirmationCode === otpId
      );
      if (!target) return { success: false, message: 'Confirmation record not found.' };

      if (
        target.receivingPartyRole !== 'Customer' ||
        (target.receivingPartyId && profile.customerId && target.receivingPartyId !== profile.customerId)
      ) {
        return {
          success: false,
          message: 'Authorization denied: Only the receiving customer may reject this transaction.',
        };
      }

      const authToken = token || getStoredAuthToken('Customer');
      const parsedNumericId =
        typeof target.id === 'number'
          ? target.id
          : parseInt(String(target.id || '').replace(/\D/g, ''), 10);
      const confirmationId =
        target.rawId ||
        (Number.isFinite(parsedNumericId) && parsedNumericId > 0 ? parsedNumericId : null) ||
        target.confirmationCode ||
        target.id;

      if (!authToken) {
        return {
          success: false,
          message: 'Authentication required to verify OTP.',
        };
      }

      if (confirmationId) {
        try {
          const res = await rejectCustomerOtpApi(confirmationId, reason);
          await Promise.allSettled([
            loadConfirmations({ force: true }),
            loadOrders({ force: true }),
            loadDashboard({ force: true }),
          ]);
          toast.info(res?.message || `Transaction ${target.transactionId} rejected.`);
          return { success: true };
        } catch (err) {
          toast.error(err.message || 'Failed to reject confirmation.');
          return { success: false, message: err.message };
        }
      }

      return { success: false, message: 'Authentication required to reject confirmation.' };
    },
    [confirmations, profile.customerId, token, loadConfirmations, loadOrders, loadDashboard]
  );

  // Notifications
  const markNotificationRead = useCallback(
    async (id) => {
      if (token && typeof id === 'number') {
        try {
          await markCustomerNotificationReadApi(id);
        } catch (err) {
          console.warn('Backend markRead notice:', err);
        }
      }
      setNotifications((prev) =>
        prev.map((n) => (n.id === id ? { ...n, isRead: true } : n))
      );
    },
    [token]
  );

  const markAllNotificationsRead = useCallback(async () => {
    if (token) {
      try {
        await markAllCustomerNotificationsReadApi();
      } catch (err) {
        console.warn('Backend readAll notice:', err);
      }
    }
    setNotifications((prev) => prev.map((n) => ({ ...n, isRead: true })));
    toast.success('All notifications marked as read.');
  }, [token]);

  const deleteNotification = useCallback(
    async (id) => {
      if (token && typeof id === 'number') {
        try {
          await deleteCustomerNotificationApi(id);
        } catch (err) {
          console.warn('Backend deleteNotification notice:', err);
        }
      }
      setNotifications((prev) => prev.filter((n) => n.id !== id));
    },
    [token]
  );

  // Profile & Delivery Addresses
  const updateProfile = useCallback(
    async (updates) => {
      const mergedProfile = {
        ...profile,
        ...updates,
        customerId: profile.customerId,
      };

      const isFullProfileSave =
        updates &&
        ('fullName' in updates ||
          'address' in updates ||
          'district' in updates ||
          'state' in updates ||
          'pinCode' in updates);

      if (token && isFullProfileSave) {
        try {
          const savedDto = await updateCustomerProfileApi(mergedProfile);
          const savedProfile = mapCustomerDtoToProfile(
            savedDto && typeof savedDto === 'object' ? savedDto : {},
            mergedProfile,
            user
          );
          setProfile(savedProfile);
          if (savedProfile.mobileNumber) {
            updateUserMobile(savedProfile.mobileNumber);
          }
        } catch (err) {
          toast.error(err?.message || 'Failed to update customer profile.');
          throw err;
        }
      } else {
        setProfile(mergedProfile);
        if (updates?.mobileNumber) {
          updateUserMobile(updates.mobileNumber);
        }
      }

      if (token) {
        await loadNotifications({ force: true });
      }

      toast.success('Customer profile updated successfully.');
    },
    [profile, token, user, updateUserMobile, loadNotifications]
  );

  const addDeliveryAddress = useCallback(
    async (newAddr) => {
      if (token) {
        try {
          const createdDto = await createCustomerAddressApi(newAddr);
          setProfile((prev) => {
            const existing = prev.deliveryAddresses || [];
            const shouldBeDefault = Boolean(createdDto?.isDefault ?? newAddr.isDefault) || existing.length === 0;
            const nextList = shouldBeDefault
              ? existing.map((a) => ({ ...a, isDefault: false }))
              : [...existing];
            const addedItem =
              createdDto && typeof createdDto === 'object' && createdDto.id
                ? { ...createdDto, isDefault: Boolean(createdDto.isDefault ?? shouldBeDefault) }
                : { ...newAddr, id: `ADDR-${Date.now()}`, isDefault: shouldBeDefault };
            return {
              ...prev,
              deliveryAddresses: [...nextList, addedItem],
              addresses: [...nextList, addedItem],
            };
          });
          toast.success('New delivery address added.');
          return createdDto;
        } catch (err) {
          toast.error(err?.message || 'Failed to add delivery address.');
          throw err;
        }
      }

      setProfile((prev) => {
        const existing = prev.deliveryAddresses || [];
        const addrId = `ADDR-${String(existing.length + 1).padStart(2, '0')}-${Date.now().toString().slice(-3)}`;
        const shouldBeDefault = Boolean(newAddr.isDefault) || existing.length === 0;
        const nextList = shouldBeDefault
          ? existing.map((a) => ({ ...a, isDefault: false }))
          : [...existing];
        return {
          ...prev,
          deliveryAddresses: [...nextList, { ...newAddr, id: addrId, isDefault: shouldBeDefault }],
        };
      });
      toast.success('New delivery address added.');
    },
    [token]
  );

  const updateDeliveryAddress = useCallback(
    async (addrId, updates) => {
      if (token && addrId !== undefined && addrId !== null && !String(addrId).startsWith('ADDR-')) {
        try {
          const updatedDto = await updateCustomerAddressApi(addrId, updates);
          setProfile((prev) => {
            const existing = prev.deliveryAddresses || [];
            const makeDefault = Boolean(updatedDto?.isDefault ?? updates.isDefault);
            const nextList = existing.map((a) => {
              if (String(a.id) === String(addrId)) {
                return { ...a, ...updates, ...(updatedDto || {}) };
              }
              return makeDefault ? { ...a, isDefault: false } : a;
            });
            return { ...prev, deliveryAddresses: nextList, addresses: nextList };
          });
          toast.success('Delivery address updated.');
          return updatedDto;
        } catch (err) {
          toast.error(err?.message || 'Failed to update delivery address.');
          throw err;
        }
      }

      setProfile((prev) => {
        const existing = prev.deliveryAddresses || [];
        const makeDefault = Boolean(updates.isDefault);
        const nextList = existing.map((a) => {
          if (a.id === addrId) {
            return { ...a, ...updates };
          }
          return makeDefault ? { ...a, isDefault: false } : a;
        });
        return { ...prev, deliveryAddresses: nextList };
      });
      toast.success('Delivery address updated.');
    },
    [token]
  );

  const deleteDeliveryAddress = useCallback(
    async (addrId) => {
      const existing = profile.deliveryAddresses || [];
      if (existing.length <= 1) {
        toast.error('At least one delivery address must be maintained.');
        return;
      }

      if (token && addrId !== undefined && addrId !== null && !String(addrId).startsWith('ADDR-')) {
        try {
          await deleteCustomerAddressApi(addrId);
        } catch (err) {
          toast.error(err?.message || 'Failed to delete delivery address.');
          return;
        }
      }

      setProfile((prev) => {
        const currentList = prev.deliveryAddresses || [];
        const remaining = currentList.filter((a) => String(a.id) !== String(addrId));
        const hasDefault = remaining.some((a) => a.isDefault);
        const normalized = hasDefault
          ? remaining
          : remaining.map((a, idx) => ({ ...a, isDefault: idx === 0 }));
        toast.info('Delivery address removed.');
        return { ...prev, deliveryAddresses: normalized, addresses: normalized };
      });
    },
    [profile.deliveryAddresses, token]
  );

  const setDefaultDeliveryAddress = useCallback(
    async (addrId) => {
      if (token && addrId !== undefined && addrId !== null && !String(addrId).startsWith('ADDR-')) {
        try {
          await setDefaultCustomerAddressApi(addrId);
        } catch (err) {
          toast.error(err?.message || 'Failed to set default delivery address.');
          return;
        }
      }

      setProfile((prev) => {
        const nextList = (prev.deliveryAddresses || []).map((a) => ({
          ...a,
          isDefault: String(a.id) === String(addrId),
        }));
        return {
          ...prev,
          deliveryAddresses: nextList,
          addresses: nextList,
        };
      });
      toast.success('Default delivery address updated.');
    },
    [token]
  );

  const resetCustomerDemoData = useCallback(() => {
    try {
      Object.values(CUSTOMER_STORAGE_KEYS).forEach((key) => {
        localStorage.removeItem(storageKey(key));
      });
    } catch {
      // Ignore storage errors
    }
    setProfile({
      ...INITIAL_CUSTOMER_PROFILE,
      authKey,
      customerId: user?.entityCode || (user?.userId ? `CUS-${user.userId}` : INITIAL_CUSTOMER_PROFILE.customerId),
      fullName: user?.fullName || user?.name || 'Customer',
      email: user?.email || '',
      mobileNumber: user?.mobile || user?.contactNumber || INITIAL_CUSTOMER_PROFILE.mobileNumber,
    });
    setCategories(CATEGORY_CATALOG);
    setProducts(INITIAL_PRODUCTS);
    setCart(INITIAL_CART);
    setOrders(INITIAL_ORDERS);
    setPurchaseHistory(INITIAL_PURCHASE_HISTORY);
    setConfirmations(INITIAL_OTP_CONFIRMATIONS);
    setNotifications(INITIAL_NOTIFICATIONS);
    setDashboardMetrics(null);
    toast.success('Customer Portal demo data restored to defaults.');
  }, [authKey, storageKey, user]);

  const value = useMemo(
    () => ({
      profile,
      customerName,
      categories,
      products,
      marketplaceLoading,
      marketplaceError,
      loadMarketplaceData,
      cart,
      cartItems,
      cartItemCount,
      cartTotalUnits,
      cartSubtotal,
      cartLoading,
      cartError,
      loadCart,
      checkoutLoading,
      checkoutError,
      orders,
      ordersLoading,
      ordersError,
      loadOrders,
      purchaseHistory,
      loadPurchases,
      confirmations,
      loadConfirmations,
      notifications,
      loadNotifications,
      loadDashboard,
      metrics,
      addToCart,
      updateCartQuantity,
      removeFromCart,
      clearCart,
      loadCartPaymentOptions,
      submitOrderPaymentReference,
      placeOrdersFromCart,
      verifyOtpConfirmation,
      expireOtpConfirmation,
      resendOtpConfirmation,
      rejectOtpConfirmation,
      markNotificationRead,
      markAllNotificationsRead,
      deleteNotification,
      refreshProfile,
      updateProfile,
      addDeliveryAddress,
      updateDeliveryAddress,
      deleteDeliveryAddress,
      setDefaultDeliveryAddress,
      resetCustomerDemoData,
    }),
    [
      profile,
      customerName,
      categories,
      products,
      marketplaceLoading,
      marketplaceError,
      loadMarketplaceData,
      cart,
      cartItems,
      cartItemCount,
      cartTotalUnits,
      cartSubtotal,
      cartLoading,
      cartError,
      loadCart,
      checkoutLoading,
      checkoutError,
      orders,
      ordersLoading,
      ordersError,
      loadOrders,
      purchaseHistory,
      loadPurchases,
      confirmations,
      loadConfirmations,
      notifications,
      loadNotifications,
      loadDashboard,
      metrics,
      addToCart,
      updateCartQuantity,
      removeFromCart,
      clearCart,
      loadCartPaymentOptions,
      submitOrderPaymentReference,
      placeOrdersFromCart,
      verifyOtpConfirmation,
      expireOtpConfirmation,
      resendOtpConfirmation,
      rejectOtpConfirmation,
      markNotificationRead,
      markAllNotificationsRead,
      deleteNotification,
      refreshProfile,
      updateProfile,
      addDeliveryAddress,
      updateDeliveryAddress,
      deleteDeliveryAddress,
      setDefaultDeliveryAddress,
      resetCustomerDemoData,
    ]
  );

  return <CustomerContext.Provider value={value}>{children}</CustomerContext.Provider>;
}

export default CustomerProvider;
