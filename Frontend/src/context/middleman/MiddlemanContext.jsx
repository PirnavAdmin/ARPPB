import React, { useState, useEffect, useMemo, useCallback, useRef } from 'react';
import { useLocation } from 'react-router-dom';
import { toast } from 'sonner';
import { MiddlemanContext } from './context';
import { INITIAL_PROFILE } from '../../data/mock/middleman/profileData';
import { generateId } from '../../utils/middleman/transactionHelpers';
import {
  calculateFifoCogs,
  calculateGrossProfit,
  calculateOutstandingPosition,
  deriveInventoryFromSales,
} from '../../utils/middleman/calculations';
import { calculatePaymentStatus } from '../../utils/middleman/paymentStatusHelpers';
import { useAuth } from '../../hooks/useAuth';
import {
  fetchMiddlemanProfile,
  fetchMiddlemanProfileById,
  updateMiddlemanProfile,
  updateMiddlemanLocation,
  mapMiddlemanDtoToProfile,
} from '../../services/profileService';
import {
  fetchMiddlemanFarmersApi,
  registerMiddlemanFarmerApi,
  updateMiddlemanFarmerApi,
  deleteMiddlemanFarmerApi,
} from '../../services/middlemanFarmerService';
import {
  fetchMiddlemanPurchasesApi,
  createMiddlemanPurchaseApi,
  updateMiddlemanPurchaseApi,
  deleteMiddlemanPurchaseApi,
} from '../../services/middlemanPurchaseService';
import {
  fetchMiddlemanDashboardApi,
  fetchMiddlemanInventoryApi,
  createMiddlemanInventoryBatchApi,
  updateMiddlemanInventoryBatchApi,
  deleteMiddlemanInventoryBatchApi,
  fetchMiddlemanLedgerSummaryApi,
  createMiddlemanLedgerApi,
  updateMiddlemanLedgerApi,
  deleteMiddlemanLedgerApi,
  settleMiddlemanLedgerApi,
  fetchMiddlemanNotificationsApi,
  createMiddlemanNotificationApi,
  markMiddlemanNotificationReadApi,
  markAllMiddlemanNotificationsReadApi,
  deleteMiddlemanNotificationApi,
} from '../../services/middleman';
import {
  fetchMiddlemanVendorsApi,
  registerMiddlemanVendorApi,
  updateMiddlemanVendorApi,
  deleteMiddlemanVendorApi,
  fetchMiddlemanVendorSalesApi,
  createMiddlemanVendorSaleApi,
  updateMiddlemanVendorSaleApi,
  deleteMiddlemanVendorSaleApi,
} from '../../services/middlemanVendorService';
import {
  fetchMiddlemanConfirmationsApi,
  verifyMiddlemanOtpApi,
  rejectMiddlemanOtpApi,
} from '../../services/middlemanConfirmationsService';
import {
  fetchMiddlemanCustomersApi,
  registerMiddlemanCustomerApi,
  updateMiddlemanCustomerApi,
  deleteMiddlemanCustomerApi,
  fetchMiddlemanCustomerSalesApi,
  createMiddlemanCustomerSaleApi,
  updateMiddlemanCustomerSaleApi,
  deleteMiddlemanCustomerSaleApi,
} from '../../services/middlemanCustomerService';

const STORAGE_KEY = 'agriconnect_middleman_state_v1';
const LEGACY_LIST_STORAGE_KEYS = [
  'farmers',
  'vendors',
  'customers',
  'purchases',
  'inventory',
  'vendor_sales',
  'customer_sales',
  'confirmations',
  'ledger',
  'notifications',
].map((key) => `${STORAGE_KEY}_${key}`);

const isConfirmedTransaction = (transaction) => {
  const otpStatus = String(transaction.otpStatus || '').toLowerCase();
  const status = String(transaction.status || '').toLowerCase();
  if (
    status === 'rejected' ||
    status === 'cancelled' ||
    otpStatus === 'rejected' ||
    otpStatus === 'cancelled'
  ) {
    return false;
  }
  return (
    otpStatus === 'confirmed' ||
    otpStatus === 'verified' ||
    status === 'completed' ||
    status === 'confirmed' ||
    status === 'accepted' ||
    status === 'processing' ||
    status === 'packed' ||
    status === 'shipped' ||
    status === 'dispatched' ||
    status === 'in transit' ||
    status === 'delivered'
  );
};

const ALL_LOADING_STATES = {
  dashboard: true,
  profile: true,
  farmers: true,
  purchases: true,
  vendors: true,
  vendorSales: true,
  customers: true,
  customerSales: true,
  inventory: true,
  ledger: true,
  confirmations: true,
  notifications: true,
};

const ALL_IDLE_STATES = Object.freeze(
  Object.fromEntries(Object.keys(ALL_LOADING_STATES).map((k) => [k, false]))
);

const DEFAULT_FETCH_TTL_MS = 30000;

const getPriorityKeysForPath = (pathname = '') => {
  const path = String(pathname || '').toLowerCase();
  if (path.includes('/farmers')) return ['farmers', 'purchases', 'ledger'];
  if (path.includes('/purchases')) return ['farmers', 'purchases'];
  if (path.includes('/sales/vendors') || path.includes('/sales-to-vendors')) {
    return ['vendors', 'inventory', 'vendorSales'];
  }
  if (path.includes('/vendors')) return ['vendors', 'vendorSales', 'ledger'];
  if (
    path.includes('/sales/customers') ||
    path.includes('/sales-to-customers') ||
    path.includes('/order-draft-save')
  ) {
    return ['customers', 'inventory', 'customerSales'];
  }
  if (path.includes('/customers')) return ['customers', 'customerSales', 'ledger'];
  if (path.includes('/inventory')) return ['inventory', 'vendorSales', 'customerSales'];
  if (
    path.includes('/sales-history') ||
    path.includes('/transaction-history') ||
    path.includes('/sales-order-history')
  ) {
    return ['purchases', 'vendorSales', 'customerSales', 'farmers', 'vendors', 'customers'];
  }
  if (path.includes('/confirmations') || path.includes('/otp')) return ['confirmations'];
  if (path.includes('/ledger')) return ['ledger', 'farmers', 'vendors', 'customers'];
  if (path.includes('/notifications')) return ['notifications'];
  if (path.includes('/profile')) return ['profile'];
  return ['dashboard', 'confirmations'];
};

const addToKeyedMap = (map, key, item) => {
  if (key === undefined || key === null || key === '') return;
  const k = String(key);
  let bucket = map.get(k);
  if (!bucket) {
    bucket = [];
    map.set(k, bucket);
  }
  bucket.push(item);
};

const collectUniqueByKeys = (map, keys) => {
  const seen = new Set();
  const out = [];
  for (const rawKey of keys) {
    if (rawKey === undefined || rawKey === null || rawKey === '') continue;
    const bucket = map.get(String(rawKey));
    if (!bucket) continue;
    for (const item of bucket) {
      if (!seen.has(item)) {
        seen.add(item);
        out.push(item);
      }
    }
  }
  return out;
};

export const MiddlemanProvider = ({ children }) => {
  const { user, token, updateUserMobile } = useAuth();
  const location = useLocation();
  const pathnameRef = useRef(location.pathname);
  const authKey = String(user?.userId || user?.fullName || '');

  useEffect(() => {
    pathnameRef.current = location.pathname;
  }, [location.pathname]);

  // Profile details may be cached; transactional lists are loaded from the backend.
  const [profile, setProfile] = useState(() => {
    const authMobile = user?.mobile || user?.contactNumber || '';
    const authName = user?.fullName || '';
    const authEmail = user?.email || '';
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_profile`);
      if (saved) {
        const parsed = JSON.parse(saved);
        if (parsed && (!authKey || parsed.authKey === authKey)) {
          if (
            parsed.businessName === 'Sri Lakshmi Venkateswara Agro Traders' ||
            parsed.registrationNumber === 'AP/GNT/REG/2021/7892'
          ) {
            return {
              ...INITIAL_PROFILE,
              authKey,
              ownerName: authName || '',
              mobile: authMobile || '',
              email: authEmail || '',
            };
          }
          return {
            ...parsed,
            mobile: parsed.mobile || authMobile || '',
            ownerName: parsed.ownerName || authName || '',
            email: parsed.email || authEmail || '',
          };
        }
      }
    } catch {
      // ignore storage errors
    }
    return {
      ...INITIAL_PROFILE,
      authKey,
      ownerName: authName || '',
      mobile: authMobile || '',
      email: authEmail || '',
    };
  });

  const [trackedAuthKey, setTrackedAuthKey] = useState(authKey);
  const [farmers, setFarmers] = useState([]);
  const [vendors, setVendors] = useState([]);
  const [customers, setCustomers] = useState([]);
  const [purchases, setPurchases] = useState([]);
  const [inventory, setInventory] = useState([]);
  const [vendorSales, setVendorSales] = useState([]);
  const [customerSales, setCustomerSales] = useState([]);
  const [confirmations, setConfirmations] = useState([]);
  const [ledger, setLedger] = useState([]);
  const [ledgerSummary, setLedgerSummary] = useState(null);
  const [notifications, setNotifications] = useState([]);

  const [dashboardData, setDashboardData] = useState(null);
  const [loadingStates, setLoadingStates] = useState(() =>
    token ? { ...ALL_LOADING_STATES } : { ...ALL_IDLE_STATES }
  );
  const [hasLoadedLists, setHasLoadedLists] = useState(false);
  const prevAuthKeyRef = useRef(authKey);
  const inFlightRef = useRef({});
  const loadedRef = useRef({});
  const lastFetchedAtRef = useRef({});
  // Use authoritative backend inventory balances directly (never overwrite with client-side sales math)
  const inventoryWithSales = useMemo(
    () => (Array.isArray(inventory) ? inventory : []),
    [inventory]
  );

  if (authKey !== trackedAuthKey) {
    setTrackedAuthKey(authKey);
    if (authKey) {
      const authMobile = user?.mobile || user?.contactNumber || '';
      const authName = user?.fullName || '';
      const authEmail = user?.email || '';
      setProfile((prev) => ({
        ...prev,
        authKey,
        ownerName: authName || prev.ownerName,
        mobile: authMobile || prev.mobile,
        email: authEmail || prev.email,
      }));
    }
    setFarmers([]);
    setVendors([]);
    setCustomers([]);
    setPurchases([]);
    setInventory([]);
    setVendorSales([]);
    setCustomerSales([]);
    setConfirmations([]);
    setLedger([]);
    setLedgerSummary(null);
    setNotifications([]);
    setDashboardData(null);
    setLoadingStates(token ? { ...ALL_LOADING_STATES } : { ...ALL_IDLE_STATES });
    setHasLoadedLists(false);
  }

  useEffect(() => {
    try {
      LEGACY_LIST_STORAGE_KEYS.forEach((key) => localStorage.removeItem(key));
    } catch {
      // Ignore storage errors.
    }
  }, []);

  useEffect(() => {
    try {
      localStorage.setItem(`${STORAGE_KEY}_profile`, JSON.stringify(profile));
    } catch {
      // Ignore storage errors.
    }
  }, [profile]);

  // Notifications helper
  const notificationsRef = useRef(notifications);
  notificationsRef.current = notifications;

  const addNotification = useCallback((notif) => {
    const newNotif = {
      id: generateId('NOT'),
      timestamp: new Date().toISOString().replace('T', ' ').slice(0, 16),
      isRead: false,
      priority: notif.priority || 'medium',
      ...notif,
    };
    setNotifications((prev) => [newNotif, ...prev]);

    // Persist to backend database MiddlemanNotifications table
    createMiddlemanNotificationApi({
      title: notif.title,
      description: notif.description,
      category: notif.category,
      priority: notif.priority,
      actorName: notif.actorName || notif.partyName,
      referenceNumber: notif.referenceNumber || notif.relatedId || notif.id,
      moduleUrl: notif.moduleUrl || notif.actionUrl,
    })
      .then((created) => {
        if (created && (created.id || created.rawId)) {
          setNotifications((prev) =>
            prev.map((n) =>
              n.id === newNotif.id
                ? { ...n, rawId: created.id || created.rawId }
                : n
            )
          );
        }
      })
      .catch((err) => {
        console.warn('Persisting middleman notification warning:', err);
      });
  }, []);

  const markNotificationAsRead = useCallback((id) => {
    const target = notificationsRef.current.find((n) => n.id === id || String(n.rawId) === String(id));
    const apiId = target?.rawId ?? id;
    setNotifications((prev) =>
      prev.map((n) => (n.id === id || String(n.rawId) === String(id) ? { ...n, isRead: true } : n))
    );
    if (apiId && !String(apiId).startsWith('NOT-')) {
      markMiddlemanNotificationReadApi(apiId).catch(() => { });
    }
  }, []);

  const markAllNotificationsAsRead = useCallback(() => {
    setNotifications((prev) => prev.map((n) => ({ ...n, isRead: true })));
    markAllMiddlemanNotificationsReadApi().catch(() => { });
  }, []);

  const deleteNotification = useCallback((id) => {
    const target = notificationsRef.current.find((n) => n.id === id || String(n.rawId) === String(id));
    const apiId = target?.rawId ?? id;
    setNotifications((prev) => prev.filter((n) => n.id !== id && String(n.rawId) !== String(id)));
    if (apiId && !String(apiId).startsWith('NOT-')) {
      deleteMiddlemanNotificationApi(apiId).catch(() => { });
    }
  }, []);

  const setResourceLoading = useCallback((key, isLoading) => {
    setLoadingStates((prev) => (prev[key] === isLoading ? prev : { ...prev, [key]: isLoading }));
  }, []);

  const runResourceFetch = useCallback(
    (key, fetcher, { force = false, ttlMs = DEFAULT_FETCH_TTL_MS } = {}) => {
      if (!token) {
        setResourceLoading(key, false);
        return Promise.resolve(null);
      }

      if (!force) {
        if (inFlightRef.current[key]) {
          return inFlightRef.current[key];
        }
        const lastFetchedAt = lastFetchedAtRef.current[key] || 0;
        if (loadedRef.current[key] && Date.now() - lastFetchedAt < ttlMs) {
          setResourceLoading(key, false);
          return Promise.resolve(null);
        }
      } else if (inFlightRef.current[key]) {
        // Wait for an active request before issuing a forced refresh when needed?
        // Actually allow forced fetch to supersede after updating state cleanly.
      }

      if (!loadedRef.current[key]) {
        setResourceLoading(key, true);
      }

      const req = (async () => {
        try {
          const result = await fetcher();
          loadedRef.current[key] = true;
          lastFetchedAtRef.current[key] = Date.now();
          return result;
        } catch (err) {
          console.error(`[MiddlemanContext] Failed to load '${key}':`, err?.message || err);
          if (force) {
            toast.error(err?.response?.data?.message || err?.message || `Failed to refresh ${key}.`);
          }
          return null;
        } finally {
          setResourceLoading(key, false);
          if (inFlightRef.current[key] === req) {
            delete inFlightRef.current[key];
          }
        }
      })();

      inFlightRef.current[key] = req;
      return req;
    },
    [token, setResourceLoading]
  );

  // Fetch Middleman profile from backend API (GET /api/v1/middleman/profile or /{id})
  const refreshProfile = useCallback(
    async (explicitId = null, options = {}) => {
      const resolvedId = explicitId && typeof explicitId === 'object' ? null : explicitId;
      const resolvedOpts = explicitId && typeof explicitId === 'object' ? explicitId : options;
      return runResourceFetch(
        'profile',
        async () => {
          const dto = resolvedId
            ? await fetchMiddlemanProfileById(resolvedId)
            : await fetchMiddlemanProfile();
          if (dto && typeof dto === 'object') {
            setProfile((prev) => mapMiddlemanDtoToProfile(dto, prev));
            if (dto.mobile) {
              updateUserMobile(dto.mobile);
            }
            return dto;
          }
          return null;
        },
        resolvedId ? { ...resolvedOpts, force: true } : resolvedOpts
      );
    },
    [runResourceFetch, updateUserMobile]
  );

  // Fetch Middleman Farmers from backend API (GET /api/v1/middleman/farmers)
  const refreshFarmers = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'farmers',
        async () => {
          const apiFarmers = await fetchMiddlemanFarmersApi();
          if (Array.isArray(apiFarmers)) {
            setFarmers(apiFarmers);
          }
          return apiFarmers;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Purchases from backend API (GET /api/v1/middleman/purchases)
  const refreshPurchases = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'purchases',
        async () => {
          const apiPurchases = await fetchMiddlemanPurchasesApi();
          if (Array.isArray(apiPurchases)) {
            setPurchases(apiPurchases);
          }
          return apiPurchases;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch unified Middleman Dashboard from backend API (GET /api/v1/middleman/dashboard)
  const refreshDashboard = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'dashboard',
        async () => {
          const data = await fetchMiddlemanDashboardApi();
          if (data && typeof data === 'object') {
            setDashboardData(data);
          }
          return data;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Inventory from backend API (GET /api/v1/middleman/inventory)
  const refreshInventory = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'inventory',
        async () => {
          const apiBatches = await fetchMiddlemanInventoryApi();
          if (Array.isArray(apiBatches)) {
            setInventory(apiBatches);
          }
          return apiBatches;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Ledger & Summary from backend API (GET /api/v1/middleman/ledger)
  const refreshLedger = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'ledger',
        async () => {
          const result = await fetchMiddlemanLedgerSummaryApi();
          if (result && Array.isArray(result.entries)) {
            setLedger(result.entries);
            if (result.summary) {
              setLedgerSummary(result.summary);
            }
          }
          return result;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Notifications from backend API (GET /api/v1/middleman/notifications)
  const refreshNotifications = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'notifications',
        async () => {
          const apiNotifs = await fetchMiddlemanNotificationsApi({ status: 'All', timeRange: 'All' });
          if (Array.isArray(apiNotifs)) {
            setNotifications(apiNotifs);
          }
          return apiNotifs;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Vendors from backend API (GET /api/v1/middleman/vendors)
  const refreshVendors = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'vendors',
        async () => {
          const apiVendors = await fetchMiddlemanVendorsApi();
          if (Array.isArray(apiVendors)) {
            setVendors(apiVendors);
          }
          return apiVendors;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Vendor Sales from backend API (GET /api/v1/middleman/vendor-sales)
  const refreshVendorSales = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'vendorSales',
        async () => {
          const apiSales = await fetchMiddlemanVendorSalesApi();
          if (Array.isArray(apiSales)) {
            setVendorSales(apiSales);
          }
          return apiSales;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Customers from backend API (GET /api/v1/middleman/customers)
  const refreshCustomers = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'customers',
        async () => {
          const apiCusts = await fetchMiddlemanCustomersApi();
          if (Array.isArray(apiCusts)) {
            setCustomers(apiCusts);
          }
          return apiCusts;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Customer Sales from backend API (GET /api/v1/middleman/customer-sales)
  const refreshCustomerSales = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'customerSales',
        async () => {
          const apiCustSales = await fetchMiddlemanCustomerSalesApi();
          if (Array.isArray(apiCustSales)) {
            setCustomerSales(apiCustSales);
          }
          return apiCustSales;
        },
        options
      ),
    [runResourceFetch]
  );

  // Fetch Middleman Confirmations from backend API (GET /api/v1/middleman/confirmations)
  const refreshConfirmations = useCallback(
    async (options = {}) =>
      runResourceFetch(
        'confirmations',
        async () => {
          const apiConfirmations = await fetchMiddlemanConfirmationsApi();
          if (Array.isArray(apiConfirmations)) {
            setConfirmations(apiConfirmations);
          }
          return apiConfirmations;
        },
        options
      ),
    [runResourceFetch]
  );

  const resourceRefreshers = useMemo(
    () => ({
      dashboard: refreshDashboard,
      profile: refreshProfile,
      notifications: refreshNotifications,
      farmers: refreshFarmers,
      purchases: refreshPurchases,
      vendors: refreshVendors,
      customers: refreshCustomers,
      inventory: refreshInventory,
      ledger: refreshLedger,
      vendorSales: refreshVendorSales,
      customerSales: refreshCustomerSales,
      confirmations: refreshConfirmations,
    }),
    [
      refreshDashboard,
      refreshProfile,
      refreshNotifications,
      refreshFarmers,
      refreshPurchases,
      refreshVendors,
      refreshCustomers,
      refreshInventory,
      refreshLedger,
      refreshVendorSales,
      refreshCustomerSales,
      refreshConfirmations,
    ]
  );

  useEffect(() => {
    if (prevAuthKeyRef.current !== authKey) {
      prevAuthKeyRef.current = authKey;
      inFlightRef.current = {};
      loadedRef.current = {};
      lastFetchedAtRef.current = {};
    }

    if (!token) {
      return undefined;
    }

    const tracker = { active: true };
    const prioritySet = new Set([
      ...getPriorityKeysForPath(pathnameRef.current),
      'profile',
      'notifications',
    ]);
    const priorityKeys = Array.from(prioritySet).filter((k) => resourceRefreshers[k]);
    const backgroundKeys = Object.keys(resourceRefreshers).filter((k) => !prioritySet.has(k));

    // Stage 1: Load the active screen's priority endpoints + header chrome concurrently first
    Promise.allSettled(priorityKeys.map((k) => resourceRefreshers[k]())).then(async () => {
      if (!tracker.active) return;
      // Stage 2: Warm remaining modules in small concurrency-3 batches so interactive clicks keep open HTTP slots
      const batchSize = 3;
      for (let i = 0; i < backgroundKeys.length; i += batchSize) {
        if (!tracker.active) return;
        const batch = backgroundKeys.slice(i, i + batchSize);
        await Promise.allSettled(batch.map((k) => resourceRefreshers[k]()));
      }
      if (tracker.active) {
        setHasLoadedLists(true);
      }
    });

    return () => {
      tracker.active = false;
    };
  }, [token, user?.role, authKey, resourceRefreshers]);

  // Prioritize data needed for newly visited routes if not yet fetched/cached
  useEffect(() => {
    if (!token) return;
    const keys = getPriorityKeysForPath(location.pathname);
    keys.forEach((k) => {
      const fn = resourceRefreshers[k];
      if (fn) {
        void fn();
      }
    });
  }, [location.pathname, token, resourceRefreshers]);

  // Profile actions (PUT /api/v1/middleman-profile/{id})
  const updateProfile = useCallback(async (data) => {
    const currentId = data?.id ?? profile?.id;
    const savedDto = await updateMiddlemanProfile(currentId, {
      ...profile,
      ...data,
    });

    if (savedDto && typeof savedDto === 'object') {
      setProfile((prev) => ({
        ...mapMiddlemanDtoToProfile(savedDto, prev),
        logo: data?.logo ?? prev.logo ?? savedDto.businessLogoUrl ?? '',
      }));
      if (savedDto.mobile) {
        updateUserMobile(savedDto.mobile);
      }
    } else {
      setProfile((prev) => ({ ...prev, ...data }));
      if (data?.mobile) {
        updateUserMobile(data.mobile);
      }
    }

    addNotification({
      title: 'Business Profile Updated',
      description: 'Your Middleman business details were saved successfully.',
      category: 'Transaction Completed',
      actionUrl: '/middleman/profile',
    });
  }, [addNotification, profile, updateUserMobile]);

  // Independent Business Location action (PUT /api/v1/middleman-profile/{id} with locationOnly: true)
  const updateBusinessLocation = useCallback(async (locationData) => {
    const currentId = locationData?.id ?? profile?.id;
    const savedDto = await updateMiddlemanLocation(currentId, locationData);

    if (savedDto && typeof savedDto === 'object') {
      setProfile((prev) => ({
        ...mapMiddlemanDtoToProfile(savedDto, prev),
        logo: prev.logo ?? savedDto.businessLogoUrl ?? '',
      }));
    } else {
      setProfile((prev) => ({
        ...prev,
        businessAddress: locationData.businessAddress ?? prev.businessAddress,
        village: locationData.village ?? prev.village,
        mandal: locationData.mandal ?? prev.mandal,
        district: locationData.district ?? prev.district,
        state: locationData.state ?? prev.state,
        pinCode: locationData.pinCode ?? prev.pinCode,
        country: locationData.country ?? prev.country,
        latitude: locationData.latitude ?? prev.latitude,
        longitude: locationData.longitude ?? prev.longitude,
      }));
    }

    addNotification({
      title: 'Business Location Updated',
      description: 'Your Principal Place of Business location and coordinates were saved successfully.',
      category: 'Transaction Completed',
      actionUrl: '/middleman/profile',
    });
    return savedDto;
  }, [addNotification, profile?.id]);

  // Farmer actions
  const addFarmer = useCallback(async (data) => {
    const saved = await registerMiddlemanFarmerApi(data);
    const savedFarmer = {
      totalPurchases: 0,
      totalQuantityPurchased: 0,
      totalPurchaseValue: 0,
      outstandingPayables: 0,
      pendingConfirmations: 0,
      status: 'Active',
      ...data,
      ...(saved && typeof saved === 'object' ? saved : {}),
    };
    setFarmers((prev) => [savedFarmer, ...prev]);

    addNotification({
      title: 'Farmer Registered',
      description: `Farmer ${savedFarmer.name} from ${savedFarmer.village} was added.`,
      category: 'Transaction Completed',
      relatedId: savedFarmer.farmerId,
      partyName: savedFarmer.name,
      actionUrl: '/middleman/farmers',
    });
    return savedFarmer;
  }, [addNotification]);

  const updateFarmer = useCallback(async (id, data) => {
    const saved = await updateMiddlemanFarmerApi(id, data);
    setFarmers((prev) =>
      prev.map((f) =>
        f.farmerId === id
          ? { ...f, ...data, ...(saved && typeof saved === 'object' ? saved : {}) }
          : f
      )
    );
    return saved;
  }, []);

  const deleteFarmer = useCallback(async (id) => {
    await deleteMiddlemanFarmerApi(id);
    setFarmers((prev) => prev.filter((f) => f.farmerId !== id && String(f.id) !== String(id)));
    return true;
  }, []);

  // Vendor actions
  const addVendor = useCallback(async (data) => {
    const saved = await registerMiddlemanVendorApi(data);
    const newVendor = {
      totalPurchases: 0,
      totalPurchaseValue: 0,
      outstandingReceivables: 0,
      status: 'Active',
      ...data,
      ...(saved && typeof saved === 'object' ? saved : {}),
    };
    setVendors((prev) => [newVendor, ...prev]);

    // Persist vendor transaction record in ledger if initial amounts present
    if (data.initialBalance || data.outstandingReceivables) {
      createMiddlemanLedgerApi({
        date: new Date().toISOString().slice(0, 10),
        transactionId: `VEN-INIT-${Date.now().toString().slice(-4)}`,
        category: 'Vendor Opening Balance',
        description: `Opening balance for ${newVendor.businessName}`,
        partyId: newVendor.vendorId,
        partyName: newVendor.businessName,
        partyCategory: 'Vendor',
        debit: Number(data.initialBalance || data.outstandingReceivables || 0),
        credit: 0,
        outstandingAmount: Number(data.initialBalance || data.outstandingReceivables || 0),
        status: 'Unpaid',
      }).catch(() => { });
    }

    addNotification({
      title: 'Vendor Registered',
      description: `Vendor ${newVendor.businessName} was added.`,
      category: 'Transaction Completed',
      relatedId: newVendor.vendorId,
      partyName: newVendor.businessName,
      actionUrl: '/middleman/vendors',
    });
    return newVendor;
  }, [addNotification]);

  const updateVendor = useCallback(async (id, data) => {
    const saved = await updateMiddlemanVendorApi(id, data);
    setVendors((prev) =>
      prev.map((v) =>
        v.vendorId === id
          ? { ...v, ...data, ...(saved && typeof saved === 'object' ? saved : {}) }
          : v
      )
    );
    return saved;
  }, []);

  const deleteVendor = useCallback(async (id) => {
    await deleteMiddlemanVendorApi(id);
    setVendors((prev) => prev.filter((v) => v.vendorId !== id && String(v.id) !== String(id)));
    return true;
  }, []);

  // Customer actions
  const addCustomer = useCallback(async (data) => {
    const saved = await registerMiddlemanCustomerApi(data);
    const newCustomer = {
      totalPurchases: 0,
      totalPurchaseValue: 0,
      outstandingReceivables: 0,
      status: 'Active',
      ...data,
      ...(saved && typeof saved === 'object' ? saved : {}),
    };
    setCustomers((prev) => [newCustomer, ...prev]);

    addNotification({
      title: 'Customer Registered',
      description: `Customer ${newCustomer.name} was added.`,
      category: 'Transaction Completed',
      relatedId: newCustomer.customerId,
      partyName: newCustomer.name,
      actionUrl: '/middleman/customers',
    });
    return newCustomer;
  }, [addNotification]);

  const updateCustomer = useCallback(async (id, data) => {
    const saved = await updateMiddlemanCustomerApi(id, data);
    setCustomers((prev) =>
      prev.map((c) =>
        c.customerId === id
          ? { ...c, ...data, ...(saved && typeof saved === 'object' ? saved : {}) }
          : c
      )
    );
    return saved;
  }, []);

  const deleteCustomer = useCallback(async (id) => {
    await deleteMiddlemanCustomerApi(id);
    setCustomers((prev) => prev.filter((c) => c.customerId !== id && String(c.id) !== String(id)));
    return true;
  }, []);

  // Purchase Actions
  const createPurchase = useCallback(async (data, isDraft = false) => {
    const tempId = generateId('PUR');
    let purchaseRecord = {
      purchaseId: tempId,
      ...data,
      otpStatus: isDraft ? 'Draft' : 'Pending',
      status: isDraft ? 'Draft' : 'Pending Confirmation',
      confirmationDate: null,
    };

    setPurchases((prev) => [purchaseRecord, ...prev]);

    try {
      const saved = await createMiddlemanPurchaseApi({ ...data, isDraft });
      if (saved && (saved.purchaseId || saved.purchaseCode)) {
        purchaseRecord = { ...purchaseRecord, ...saved };
        setPurchases((prev) =>
          prev.map((p) => (p.purchaseId === tempId ? purchaseRecord : p))
        );
      }
    } catch (err) {
      setPurchases((prev) => prev.filter((p) => p.purchaseId !== tempId));
      const msg = err?.response?.data?.message || err?.message || 'Failed to create purchase.';
      throw new Error(msg);
    }

    if (!isDraft) {
      void Promise.allSettled([refreshLedger({ force: true }), refreshConfirmations({ force: true })]);

      addNotification({
        title: 'Farmer Purchase OTP Sent',
        description: `Pending OTP confirmation from ${data.farmerName} for ${data.quantity} ${data.unit || 'Quintal'} ${data.cropName}.`,
        category: 'Farmer Purchase Confirmation',
        relatedId: purchaseRecord.purchaseId,
        partyName: data.farmerName,
        actionUrl: '/middleman/confirmations',
      });
    }

    return purchaseRecord;
  }, [addNotification, refreshConfirmations, refreshLedger]);

  const updatePurchase = useCallback(async (id, data, isDraft = false) => {
    const saved = await updateMiddlemanPurchaseApi(id, { ...data, isDraft });
    if (saved) {
      setPurchases((prev) =>
        prev.map((p) => (p.purchaseId === id || String(p.id) === String(id) ? { ...p, ...saved } : p))
      );
    }
    if (!isDraft) {
      void Promise.allSettled([refreshLedger({ force: true }), refreshConfirmations({ force: true })]);
    }
    return saved;
  }, [refreshConfirmations, refreshLedger]);

  const deletePurchase = useCallback(async (id) => {
    await deleteMiddlemanPurchaseApi(id);
    setPurchases((prev) => prev.filter((p) => p.purchaseId !== id && String(p.id) !== String(id)));
    return true;
  }, []);

  // Vendor Sale Actions
  const createVendorSale = useCallback(async (data, isDraft = false) => {
    const saleId = generateId('SAL');
    let saleRecord = {
      saleId,
      ...data,
      otpStatus: isDraft ? 'Draft' : 'Pending',
      status: isDraft ? 'Draft' : 'Pending Confirmation',
      confirmationDate: null,
      cogs: 0,
    };

    setVendorSales((prev) => [saleRecord, ...prev]);

    try {
      const saved = await createMiddlemanVendorSaleApi({ ...data, isDraft });
      if (!saved) {
        throw new Error('The server did not return the saved vendor sale.');
      }
      if (saved.saleId || saved.saleCode || saved.id) {
        saleRecord = { ...saleRecord, ...saved };
        setVendorSales((prev) =>
          prev.map((s) => (s.saleId === saleId ? saleRecord : s))
        );
      }
    } catch (err) {
      setVendorSales((prev) => prev.filter((sale) => sale.saleId !== saleId));
      throw err;
    }

    if (!isDraft) {
      void Promise.allSettled([refreshLedger({ force: true }), refreshConfirmations({ force: true })]);

      addNotification({
        title: 'Vendor Sale OTP Sent',
        description: `Pending OTP confirmation from ${data.businessName} for ${data.quantity} ${data.unit || 'Quintal'} ${data.cropName}.`,
        category: 'Vendor Purchase Confirmation',
        relatedId: saleRecord.saleId,
        partyName: data.businessName,
        actionUrl: '/middleman/confirmations',
      });
    }

    return saleRecord;
  }, [addNotification, refreshConfirmations, refreshLedger]);

  const updateVendorSale = useCallback(async (id, data, isDraft = false) => {
    const saved = await updateMiddlemanVendorSaleApi(id, { ...data, isDraft });
    if (saved) {
      setVendorSales((prev) =>
        prev.map((s) => (s.saleId === id || String(s.id) === String(id) ? { ...s, ...saved } : s))
      );
    }
    if (!isDraft) {
      void Promise.allSettled([refreshLedger({ force: true }), refreshConfirmations({ force: true })]);
    }
    return saved;
  }, [refreshConfirmations, refreshLedger]);

  const deleteVendorSale = useCallback(async (id) => {
    await deleteMiddlemanVendorSaleApi(id);
    setVendorSales((prev) => prev.filter((s) => s.saleId !== id && String(s.id) !== String(id)));
    return true;
  }, []);

  // Customer Sale Actions
      const createCustomerSale = useCallback(async (data, isDraft = false) => {
        const tempSaleId = generateId('CUS-SAL');
        let saleRecord = {
          saleId: tempSaleId,
          ...data,
          otpStatus: isDraft ? 'Draft' : 'Pending',
          status: isDraft ? 'Draft' : 'Pending Confirmation',
          confirmationDate: null,
          cogs: 0,
        };

        setCustomerSales((prev) => [saleRecord, ...prev]);

        try {
          const saved = await createMiddlemanCustomerSaleApi(data, isDraft);
          if (!saved) {
            throw new Error('The server did not return the saved customer sale.');
          }
          if (saved.saleId || saved.id) {
            saleRecord = { ...saleRecord, ...saved };
            setCustomerSales((prev) => prev.map((s) => (s.saleId === tempSaleId ? saleRecord : s)));
          }
        } catch (err) {
          setCustomerSales((prev) => prev.filter((sale) => sale.saleId !== tempSaleId));
          throw err;
        }

        const resolvedSaleId = saleRecord.saleId || tempSaleId;

        if (!isDraft) {
          void Promise.allSettled([refreshLedger({ force: true }), refreshConfirmations({ force: true })]);

          addNotification({
            title: 'Customer Sale OTP Sent',
            description: `Pending OTP confirmation from ${data.customerName} for ${data.quantity} ${data.unit || 'Quintal'} ${data.cropName}.`,
            category: 'Customer Purchase Confirmation',
            relatedId: resolvedSaleId,
            partyName: data.customerName,
            actionUrl: '/middleman/confirmations',
          });
        }

        return saleRecord;
      }, [addNotification, refreshConfirmations, refreshLedger]);

      const updateCustomerSale = useCallback(async (id, data, isDraft = false) => {
        const saved = await updateMiddlemanCustomerSaleApi(id, data, isDraft);
        if (saved) {
          setCustomerSales((prev) =>
            prev.map((s) => (s.saleId === id || String(s.id) === String(id) ? { ...s, ...saved } : s))
          );
        }
        if (!isDraft) {
          void Promise.allSettled([refreshLedger({ force: true }), refreshConfirmations({ force: true })]);
        }
        return saved;
      }, [refreshConfirmations, refreshLedger]);

      const deleteCustomerSale = useCallback(async (id) => {
        await deleteMiddlemanCustomerSaleApi(id);
        setCustomerSales((prev) => prev.filter((s) => s.saleId !== id && String(s.id) !== String(id)));
        return true;
      }, []);

      // Centralized OTP Confirmation Action (Server-verified so DB triggers & inventory stay authoritative)
      const confirmTransaction = useCallback(async (confirmationId, otpCode) => {
        const confItem = confirmations.find(
          (c) =>
            c.confirmationCode === confirmationId ||
            c.confirmationId === confirmationId ||
            c.id === confirmationId ||
            c.transactionId === confirmationId
        );
        if (confItem && String(confItem.otpStatus || '').toLowerCase() === 'confirmed') {
          return {
            success: true,
            message: `Transaction ${confItem.transactionId || confirmationId} is already confirmed.`,
          };
        }

        const targetId =
          confItem?.confirmationCode ||
          confItem?.confirmationId ||
          confItem?.transactionId ||
          confItem?.id ||
          confirmationId;
        const codeToVerify = otpCode || confItem?.demoOtpCode || confItem?.otpCode || '';
        if (!String(codeToVerify).trim()) {
          return {
            success: false,
            message: 'Please enter the OTP code or click Resend Fresh OTP.',
          };
        }

        const verifyRes = await verifyMiddlemanOtpApi(targetId, codeToVerify);
        if (!verifyRes?.success) {
          void refreshConfirmations({ force: true });
          return {
            success: false,
            message:
              verifyRes?.message ||
              `Verification failed for ${confItem?.transactionId || targetId}. Please retry.`,
          };
        }

        const verifiedDto = verifyRes.data || {};
        const now =
          verifiedDto.confirmationDate ||
          new Date().toISOString().replace('T', ' ').slice(0, 16);
        const resolvedTxnId = verifiedDto.transactionId || confItem?.transactionId;
        const resolvedTxnType = verifiedDto.transactionType || confItem?.transactionType;

        // 1. Update confirmation status in local state now that backend committed
        setConfirmations((prev) =>
          prev.map((c) => {
            const isMatch =
              (confItem &&
                (c.confirmationCode === confItem.confirmationCode ||
                  c.confirmationId === confItem.confirmationId ||
                  c.id === confItem.id)) ||
              c.confirmationCode === targetId ||
              c.confirmationId === targetId ||
              c.id === targetId ||
              (resolvedTxnId && c.transactionId === resolvedTxnId);
            return isMatch
              ? { ...c, ...verifiedDto, otpStatus: 'Confirmed', confirmationDate: now }
              : c;
          })
        );

        // 2. Reflect confirmed status on linked transaction lists immediately
        if (resolvedTxnId) {
          if (resolvedTxnType === 'Farmer Purchase') {
            setPurchases((prev) =>
              prev.map((p) =>
                p.purchaseId === resolvedTxnId || p.purchaseCode === resolvedTxnId
                  ? { ...p, otpStatus: 'Confirmed', status: 'Completed', confirmationDate: now }
                  : p
              )
            );
          } else if (resolvedTxnType === 'Vendor Sale') {
            setVendorSales((prev) =>
              prev.map((s) =>
                s.saleId === resolvedTxnId || s.saleCode === resolvedTxnId
                  ? { ...s, otpStatus: 'Confirmed', status: 'Completed', confirmationDate: now }
                  : s
              )
            );
          } else if (resolvedTxnType === 'Customer Sale') {
            setCustomerSales((prev) =>
              prev.map((s) =>
                s.saleId === resolvedTxnId || s.saleCode === resolvedTxnId
                  ? { ...s, otpStatus: 'Confirmed', status: 'Completed', confirmationDate: now }
                  : s
              )
            );
          }
        }

        // 3. Re-sync authoritative DB state (inventory, ledger, notifications, dashboard) updated by backend & triggers
        void Promise.allSettled([
          refreshConfirmations({ force: true }),
          refreshPurchases({ force: true }),
          refreshVendorSales({ force: true }),
          refreshCustomerSales({ force: true }),
          refreshInventory({ force: true }),
          refreshLedger({ force: true }),
          refreshNotifications({ force: true }),
          refreshDashboard({ force: true }),
        ]);

        return {
          success: true,
          message:
            verifyRes.message ||
            `Transaction ${resolvedTxnId || targetId} authorized! Stock & ledger records updated.`,
        };
      }, [
        confirmations,
        refreshConfirmations,
        refreshPurchases,
        refreshVendorSales,
        refreshCustomerSales,
        refreshInventory,
        refreshLedger,
        refreshNotifications,
        refreshDashboard,
      ]);

      // Reject Transaction Action
      const rejectTransaction = useCallback(async (confirmationId, reason = 'Verification rejected by party.') => {
        const confItem = confirmations.find(
          (c) =>
            c.confirmationCode === confirmationId ||
            c.confirmationId === confirmationId ||
            c.id === confirmationId ||
            c.transactionId === confirmationId
        );
        const targetId =
          confItem?.confirmationCode ||
          confItem?.confirmationId ||
          confItem?.transactionId ||
          confItem?.id ||
          confirmationId;

        const rejectRes = await rejectMiddlemanOtpApi(targetId, reason);
        if (!rejectRes?.success) {
          void refreshConfirmations({ force: true });
          return {
            success: false,
            message: rejectRes?.message || 'Failed to reject transaction verification.',
          };
        }

        const resolvedTxnId = rejectRes.data?.transactionId || confItem?.transactionId;
        const resolvedTxnType = rejectRes.data?.transactionType || confItem?.transactionType;

        setConfirmations((prev) =>
          prev.map((c) => {
            const isMatch =
              (confItem &&
                (c.confirmationCode === confItem.confirmationCode ||
                  c.confirmationId === confItem.confirmationId ||
                  c.id === confItem.id)) ||
              c.confirmationCode === targetId ||
              c.confirmationId === targetId ||
              c.id === targetId ||
              (resolvedTxnId && c.transactionId === resolvedTxnId);
            return isMatch
              ? { ...c, otpStatus: 'Rejected', notes: `${c.notes || ''} [Rejected: ${reason}]`.trim() }
              : c;
          })
        );

        if (resolvedTxnId) {
          if (resolvedTxnType === 'Farmer Purchase') {
            setPurchases((prev) =>
              prev.map((p) =>
                p.purchaseId === resolvedTxnId || p.purchaseCode === resolvedTxnId
                  ? { ...p, otpStatus: 'Rejected', status: 'Cancelled' }
                  : p
              )
            );
          } else if (resolvedTxnType === 'Vendor Sale') {
            setVendorSales((prev) =>
              prev.map((s) =>
                s.saleId === resolvedTxnId || s.saleCode === resolvedTxnId
                  ? { ...s, otpStatus: 'Rejected', status: 'Cancelled' }
                  : s
              )
            );
          } else if (resolvedTxnType === 'Customer Sale') {
            setCustomerSales((prev) =>
              prev.map((s) =>
                s.saleId === resolvedTxnId || s.saleCode === resolvedTxnId
                  ? { ...s, otpStatus: 'Rejected', status: 'Cancelled' }
                  : s
              )
            );
          }
        }

        void Promise.allSettled([
          refreshConfirmations({ force: true }),
          refreshPurchases({ force: true }),
          refreshVendorSales({ force: true }),
          refreshCustomerSales({ force: true }),
          refreshNotifications({ force: true }),
          refreshDashboard({ force: true }),
        ]);

        return {
          success: true,
          message: rejectRes.message || `Transaction ${resolvedTxnId || targetId} rejected.`,
        };
      }, [
        confirmations,
        refreshConfirmations,
        refreshPurchases,
        refreshVendorSales,
        refreshCustomerSales,
        refreshNotifications,
        refreshDashboard,
      ]);

      // Inventory Batch Actions
      const addInventoryBatch = useCallback(async (data) => {
        const purchasedQty = Number(data.purchasedQuantity ?? data.quantity ?? 0);
        const rate = Number(data.purchaseRate ?? data.rate ?? 0);
        const charges = Number(data.allocatedCharges ?? data.additionalCharges ?? 0);
        const payload = {
          cropName: data.cropName || '',
          variety: data.variety || 'Standard',
          farmerId: data.farmerId || 'FAR-0001',
          farmerName: data.farmerName || 'Registered Farmer',
          purchaseId: data.purchaseId || generateId('PUR'),
          purchaseDate: data.purchaseDate || new Date().toISOString().slice(0, 10),
          purchasedQuantity: purchasedQty,
          availableQuantity: Number(data.availableQuantity ?? purchasedQty),
          soldQuantity: Number(data.soldQuantity || 0),
          purchaseRate: rate,
          allocatedCharges: charges,
          averageCost: Number(data.averageCost || (purchasedQty > 0 ? (purchasedQty * rate + charges) / purchasedQty : rate)),
          quality: data.quality || 'Grade A',
          status: 'In Stock',
          godownLocation: data.godownLocation || 'Main AMC Warehouse',
          unit: data.unit || 'Quintal',
          minimumThreshold: Number(data.minimumThreshold || 10),
          ...data,
        };
        const saved = await createMiddlemanInventoryBatchApi(payload);
        const savedBatch = { ...payload, ...(saved && typeof saved === 'object' ? saved : {}) };
        setInventory((prev) => [savedBatch, ...prev]);
        return savedBatch;
      }, []);

      const updateInventoryBatch = useCallback(async (id, data) => {
        const saved = await updateMiddlemanInventoryBatchApi(id, data);
        setInventory((prev) =>
          prev.map((b) =>
            b.stockId === id || b.id === id
              ? { ...b, ...data, ...(saved && typeof saved === 'object' ? saved : {}) }
              : b
          )
        );
        return saved;
      }, []);

      const deleteInventoryBatch = useCallback(async (id) => {
        await deleteMiddlemanInventoryBatchApi(id);
        setInventory((prev) => prev.filter((b) => b.stockId !== id && String(b.id) !== String(id)));
        return true;
      }, []);

      // Ledger Actions
      const addLedgerEntry = useCallback(async (data) => {
        const ledgerId = generateId('LED');
        const newEntry = {
          ledgerId,
          date: data.date || new Date().toISOString().slice(0, 10),
          debit: Number(data.debit || 0),
          credit: Number(data.credit || 0),
          status: data.status || 'Unpaid',
          settledAmount: Number(data.settledAmount || 0),
          outstandingAmount: Number(data.outstandingAmount || (data.debit > 0 ? data.debit : data.credit) || 0),
          ...data,
        };
        setLedger((prev) => [newEntry, ...prev]);
        try {
          const saved = await createMiddlemanLedgerApi(newEntry);
          if (saved && (saved.ledgerId || saved.id)) {
            setLedger((prev) =>
              prev.map((l) => (l.ledgerId === ledgerId ? { ...l, ...saved } : l))
            );
            return saved;
          }
        } catch (err) {
          console.warn('Creating ledger entry issue:', err);
        }
        return newEntry;
      }, []);

      const updateLedgerEntry = useCallback(async (id, data) => {
        setLedger((prev) =>
          prev.map((l) => (l.ledgerId === id || l.id === id ? { ...l, ...data } : l))
        );
        try {
          const saved = await updateMiddlemanLedgerApi(id, data);
          if (saved && (saved.ledgerId || saved.id)) {
            setLedger((prev) =>
              prev.map((l) => (l.ledgerId === id || l.id === id ? { ...l, ...saved } : l))
            );
          }
          return saved;
        } catch (err) {
          console.warn('Updating ledger entry issue:', err);
          return null;
        }
      }, []);

      const deleteLedgerEntry = useCallback(async (id) => {
        await deleteMiddlemanLedgerApi(id);
        setLedger((prev) => prev.filter((l) => l.ledgerId !== id && String(l.id) !== String(id)));
        return true;
      }, []);

      // Settle Ledger Entry (persisted directly to database with cross-screen synchronization)
      const settleLedgerEntry = useCallback(async (ledgerId, settledAmount, extra = {}) => {
        let numericId = extra?.id ?? extra?.raw?.id ?? (typeof ledgerId === 'number' ? ledgerId : null);
        if (!numericId) {
          const match = ledger.find((l) => l.ledgerId === ledgerId || l.id === ledgerId);
          if (match?.id) numericId = match.id;
        }

        const amountNum = Number(settledAmount);
        if (amountNum <= 0) {
          throw new Error('Settlement amount must be greater than zero.');
        }

        const targetEntry = ledger.find((l) => l.ledgerId === ledgerId || l.id === ledgerId || (numericId && l.id === numericId));
        if (targetEntry) {
          const currentOutstanding = targetEntry.outstandingAmount > 0
            ? Number(targetEntry.outstandingAmount)
            : Math.max(0, (targetEntry.debit > 0 ? targetEntry.debit : targetEntry.credit) - (Number(targetEntry.settledAmount) || 0));
          if (amountNum > currentOutstanding) {
            throw new Error(`Settlement amount (₹${amountNum.toLocaleString('en-IN')}) cannot exceed current outstanding balance (₹${currentOutstanding.toLocaleString('en-IN')}).`);
          }
        }

        try {
          const saved = await settleMiddlemanLedgerApi(numericId || ledgerId, amountNum, {
            ...extra,
            id: numericId,
          });

          if (!saved || (!saved.id && !saved.ledgerId)) {
            throw new Error('The payment could not be confirmed by the server. Check the ledger before retrying.');
          }

          setLedger((prev) =>
            prev.map((item) => {
              const matchesEntry =
                item.ledgerId === ledgerId ||
                item.id === ledgerId ||
                (numericId && Number(item.id) === Number(numericId)) ||
                (saved.id && Number(item.id) === Number(saved.id));

              return matchesEntry
                ? { ...item, ...saved, runningBalance: item.runningBalance }
                : item;
            })
          );

          const refreshes = [refreshDashboard];
          if (targetEntry?.partyCategory === 'Farmer') {
            refreshes.push(refreshPurchases, refreshFarmers);
          } else if (targetEntry?.partyCategory === 'Vendor') {
            refreshes.push(refreshVendorSales, refreshVendors);
          } else if (targetEntry?.partyCategory === 'Customer') {
            refreshes.push(refreshCustomerSales, refreshCustomers);
          }
          void Promise.allSettled(refreshes.map((refresh) => refresh({ force: true })));

          return { success: true, saved };
        } catch (err) {
          console.warn('settleMiddlemanLedgerApi error:', err);
          throw err;
        }
      }, [
        ledger,
        refreshPurchases,
        refreshVendorSales,
        refreshCustomerSales,
        refreshFarmers,
        refreshVendors,
        refreshCustomers,
        refreshDashboard,
      ]);

      // Pre-indexed Map lookups to eliminate O(N*M) nested filtering across enrichment memos
      const ledgerIndexes = useMemo(() => {
        const byTxn = new Map();
        const farmerByParty = new Map();
        const vendorByParty = new Map();
        const customerByParty = new Map();

        for (const l of ledger) {
          addToKeyedMap(byTxn, l.transactionId, l);
          const targetMap =
            l.partyCategory === 'Farmer'
              ? farmerByParty
              : l.partyCategory === 'Vendor'
              ? vendorByParty
              : l.partyCategory === 'Customer'
              ? customerByParty
              : null;
          if (targetMap) {
            addToKeyedMap(targetMap, l.partyId, l);
            addToKeyedMap(targetMap, l.partyName, l);
          }
        }

        return { byTxn, farmerByParty, vendorByParty, customerByParty };
      }, [ledger]);

      const buildEnrichedTransaction = useCallback((record, amountField, idKeys) => {
        const total = Number(record[amountField] ?? record.totalAmount ?? record.finalAmount ?? 0);
        const matchingLedgers = collectUniqueByKeys(ledgerIndexes.byTxn, idKeys);
        const paidFromLedger = matchingLedgers.reduce((sum, l) => sum + (Number(l.settledAmount) || 0), 0);
        const paid = Math.max(Number(record.paidAmount) || 0, paidFromLedger);
        const outstanding = matchingLedgers.length > 0 && matchingLedgers[0].outstandingAmount !== undefined
          ? Number(matchingLedgers[0].outstandingAmount)
          : Math.max(0, total - paid);
        const status = calculatePaymentStatus(total, paid, outstanding, record.status);
        const paymentHistory = (matchingLedgers[0]?.paymentHistory && matchingLedgers[0].paymentHistory.length > 0)
          ? matchingLedgers[0].paymentHistory
          : (record.paymentHistory || []);

        return {
          ...record,
          paidAmount: paid,
          outstandingAmount: outstanding,
          paymentStatus: status,
          paymentHistory,
        };
      }, [ledgerIndexes]);

      // Live Reconciled Datasets with Payment Status, Outstandings, and History
      const enrichedPurchases = useMemo(
        () => purchases.map((p) => buildEnrichedTransaction(p, 'totalAmount', [p.purchaseId, p.id, p.purchaseCode])),
        [purchases, buildEnrichedTransaction]
      );

      const enrichedVendorSales = useMemo(
        () => vendorSales.map((s) => buildEnrichedTransaction(s, 'totalAmount', [s.saleId, s.id])),
        [vendorSales, buildEnrichedTransaction]
      );

      const enrichedCustomerSales = useMemo(
        () => customerSales.map((s) => buildEnrichedTransaction(s, 'finalAmount', [s.saleId, s.id])),
        [customerSales, buildEnrichedTransaction]
      );

      const purchasesByFarmerKey = useMemo(() => {
        const map = new Map();
        for (const p of enrichedPurchases) {
          addToKeyedMap(map, p.farmerId, p);
          addToKeyedMap(map, p.farmerName, p);
        }
        return map;
      }, [enrichedPurchases]);

      const enrichedFarmers = useMemo(() => {
        return farmers.map((f) => {
          const keys = [f.farmerId, f.id ? String(f.id) : null, f.name];
          const farmerPurchases = collectUniqueByKeys(purchasesByFarmerKey, keys);
          const totalCount = farmerPurchases.length || Number(f.totalPurchases || 0);
          const totalQty = farmerPurchases.reduce((sum, p) => sum + (Number(p.quantity) || 0), 0) || Number(f.totalQuantityPurchased || 0);
          const totalVal = farmerPurchases.reduce((sum, p) => sum + (Number(p.totalAmount) || 0), 0) || Number(f.totalPurchaseValue || 0);
          const totalPaid = farmerPurchases.reduce((sum, p) => sum + (Number(p.paidAmount) || 0), 0);

          const farmerLedgers = collectUniqueByKeys(ledgerIndexes.farmerByParty, keys);
          const dueFromLedger = farmerLedgers.reduce((sum, l) => sum + (Number(l.outstandingAmount) || 0), 0);
          const dueFromPurchases = farmerPurchases.reduce((sum, p) => sum + (Number(p.outstandingAmount) || 0), 0);
          const outstanding = farmerLedgers.length > 0 ? dueFromLedger : (farmerPurchases.length > 0 ? dueFromPurchases : Number(f.outstandingPayables || 0));

          const unpaidCount = farmerPurchases.filter((p) => p.paymentStatus === 'Unpaid').length;
          const partiallyPaidCount = farmerPurchases.filter((p) => p.paymentStatus === 'Partially Paid').length;
          const paidCount = farmerPurchases.filter((p) => p.paymentStatus === 'Paid').length;

          return {
            ...f,
            totalPurchases: totalCount,
            totalQuantityPurchased: totalQty,
            totalPurchaseValue: totalVal,
            totalPaid,
            outstandingPayables: outstanding,
            unpaidCount,
            partiallyPaidCount,
            paidCount,
            purchases: farmerPurchases,
          };
        });
      }, [farmers, purchasesByFarmerKey, ledgerIndexes]);

      const vendorSalesByVendorKey = useMemo(() => {
        const map = new Map();
        for (const s of enrichedVendorSales) {
          addToKeyedMap(map, s.vendorId, s);
          addToKeyedMap(map, s.businessName, s);
        }
        return map;
      }, [enrichedVendorSales]);

      const enrichedVendors = useMemo(() => {
        return vendors.map((v) => {
          const keys = [v.vendorId, v.id ? String(v.id) : null, v.businessName];
          const vSales = collectUniqueByKeys(vendorSalesByVendorKey, keys);
          const totalCount = vSales.length || Number(v.totalPurchases || 0);
          const totalVal = vSales.reduce((sum, s) => sum + (Number(s.totalAmount ?? s.finalAmount) || 0), 0) || Number(v.totalPurchaseValue || 0);
          const totalRec = vSales.reduce((sum, s) => sum + (Number(s.paidAmount) || 0), 0);

          const vLedgers = collectUniqueByKeys(ledgerIndexes.vendorByParty, keys);
          const dueFromLedger = vLedgers.reduce((sum, l) => sum + (Number(l.outstandingAmount) || 0), 0);
          const dueFromSales = vSales.reduce((sum, s) => sum + (Number(s.outstandingAmount) || 0), 0);
          const outstanding = vLedgers.length > 0 ? dueFromLedger : (vSales.length > 0 ? dueFromSales : Number(v.outstandingReceivables || 0));

          const unpaidCount = vSales.filter((s) => s.paymentStatus === 'Unpaid').length;
          const partiallyPaidCount = vSales.filter((s) => s.paymentStatus === 'Partially Paid').length;
          const paidCount = vSales.filter((s) => s.paymentStatus === 'Paid').length;

          return {
            ...v,
            totalPurchases: totalCount,
            totalPurchaseValue: totalVal,
            totalReceived: totalRec,
            outstandingReceivables: outstanding,
            unpaidCount,
            partiallyPaidCount,
            paidCount,
            sales: vSales,
          };
        });
      }, [vendors, vendorSalesByVendorKey, ledgerIndexes]);

      const customerSalesByCustomerKey = useMemo(() => {
        const map = new Map();
        for (const s of enrichedCustomerSales) {
          addToKeyedMap(map, s.customerId, s);
          addToKeyedMap(map, s.customerName, s);
        }
        return map;
      }, [enrichedCustomerSales]);

      const enrichedCustomers = useMemo(() => {
        return customers.map((c) => {
          const keys = [c.customerId, c.id ? String(c.id) : null, c.name];
          const cSales = collectUniqueByKeys(customerSalesByCustomerKey, keys);
          const totalCount = cSales.length || Number(c.totalPurchases || 0);
          const totalVal = cSales.reduce((sum, s) => sum + (Number(s.finalAmount ?? s.totalAmount) || 0), 0) || Number(c.totalPurchaseValue || 0);
          const totalRec = cSales.reduce((sum, s) => sum + (Number(s.paidAmount) || 0), 0);

          const cLedgers = collectUniqueByKeys(ledgerIndexes.customerByParty, keys);
          const dueFromLedger = cLedgers.reduce((sum, l) => sum + (Number(l.outstandingAmount) || 0), 0);
          const dueFromSales = cSales.reduce((sum, s) => sum + (Number(s.outstandingAmount) || 0), 0);
          const outstanding = cLedgers.length > 0 ? dueFromLedger : (cSales.length > 0 ? dueFromSales : Number(c.outstandingReceivables || 0));

          const unpaidCount = cSales.filter((s) => s.paymentStatus === 'Unpaid').length;
          const partiallyPaidCount = cSales.filter((s) => s.paymentStatus === 'Partially Paid').length;
          const paidCount = cSales.filter((s) => s.paymentStatus === 'Paid').length;

          return {
            ...c,
            totalPurchases: totalCount,
            totalPurchaseValue: totalVal,
            totalReceived: totalRec,
            outstandingReceivables: outstanding,
            unpaidCount,
            partiallyPaidCount,
            paidCount,
            sales: cSales,
          };
        });
      }, [customers, customerSalesByCustomerKey, ledgerIndexes]);

      // Compute Live Dashboard Metrics from real loaded Middleman datasets
      const dashboardMetrics = useMemo(() => {
        const totalFarmers = enrichedFarmers.length;
        const totalVendors = enrichedVendors.length;
        const totalCustomers = enrichedCustomers.length;

        const confirmedPurchases = enrichedPurchases.filter(isConfirmedTransaction);
        const totalPurchasesCount = confirmedPurchases.length;
        const totalPurchaseValue = confirmedPurchases.reduce((acc, p) => acc + (Number(p.totalAmount) || 0), 0);

        const confirmedVendorSales = enrichedVendorSales.filter(isConfirmedTransaction);
        const confirmedCustomerSales = enrichedCustomerSales.filter(isConfirmedTransaction);
        const totalSalesCount = confirmedVendorSales.length + confirmedCustomerSales.length;

        const vendorSalesVal = confirmedVendorSales.reduce((acc, s) => acc + (Number(s.totalAmount) || 0), 0);
        const customerSalesVal = confirmedCustomerSales.reduce((acc, s) => acc + (Number(s.finalAmount) || 0), 0);
        const totalSalesValue = vendorSalesVal + customerSalesVal;

        const availableInventory = inventoryWithSales.reduce(
          (acc, batch) => acc + (Number(batch.availableQuantity) || 0),
          0
        );

        // Receivables & Payables
        const totalReceivables = ledger
          .filter((l) => (l.partyCategory === 'Vendor' || l.partyCategory === 'Customer') && l.status !== 'Paid')
          .reduce((acc, l) => acc + (Number(l.outstandingAmount) || 0), 0);

        const totalPayables = ledger
          .filter((l) => l.partyCategory === 'Farmer' && l.status !== 'Paid')
          .reduce((acc, l) => acc + (Number(l.outstandingAmount) || 0), 0);

        const amountReceived = ledger
          .filter((l) => l.partyCategory === 'Vendor' || l.partyCategory === 'Customer')
          .reduce((acc, l) => acc + (Number(l.settledAmount) || 0), 0);

        const amountPaid = ledger
          .filter((l) => l.partyCategory === 'Farmer')
          .reduce((acc, l) => acc + (Number(l.settledAmount) || 0), 0);

        // Cost of Goods Sold from confirmed sales
        const cogsAllocation = calculateFifoCogs(inventory, [
          ...confirmedVendorSales,
          ...confirmedCustomerSales,
        ]);
        const cogsComplete =
          cogsAllocation.unallocatedQuantity <= 0.000001 &&
          cogsAllocation.unpricedQuantity <= 0.000001;
        const totalCogs = cogsAllocation.cogs;
        const profitMetrics = calculateGrossProfit(totalSalesValue, totalCogs);
        const { netOutstanding } = calculateOutstandingPosition(totalReceivables, totalPayables);

        // Monthly Purchase vs Sales comparison built from the exact same confirmed datasets
        const monthlyMap = new Map();
        const ensureMonthBucket = (rawDate) => {
          const parsed = new Date(rawDate);
          if (Number.isNaN(parsed.getTime())) return null;
          const year = parsed.getFullYear();
          const monthIdx = parsed.getMonth();
          const key = `${year}-${String(monthIdx + 1).padStart(2, '0')}`;
          if (!monthlyMap.has(key)) {
            const shortMonth = parsed.toLocaleString('en-US', { month: 'short' });
            monthlyMap.set(key, {
              month: shortMonth,
              monthKey: key,
              monthLabel: `${shortMonth} ${year}`,
              purchases: 0,
              farmerPurchases: 0,
              vendorSales: 0,
              customerSales: 0,
              totalSales: 0,
              transactionCount: 0,
            });
          }
          return monthlyMap.get(key);
        };

        for (const p of confirmedPurchases) {
          const bucket = ensureMonthBucket(p.purchaseDate || p.createdAt);
          if (!bucket) continue;
          const amt = Number(p.totalAmount) || 0;
          bucket.purchases += amt;
          bucket.farmerPurchases += amt;
          bucket.transactionCount += 1;
        }
        for (const s of confirmedVendorSales) {
          const bucket = ensureMonthBucket(s.salesDate || s.saleDate || s.createdAt);
          if (!bucket) continue;
          const amt = Number(s.totalAmount) || 0;
          bucket.vendorSales += amt;
          bucket.totalSales += amt;
          bucket.transactionCount += 1;
        }
        for (const s of confirmedCustomerSales) {
          const bucket = ensureMonthBucket(s.salesDate || s.saleDate || s.createdAt);
          if (!bucket) continue;
          const amt = Number(s.finalAmount ?? s.totalAmount) || 0;
          bucket.customerSales += amt;
          bucket.totalSales += amt;
          bucket.transactionCount += 1;
        }

        const monthlyComparison = Array.from(monthlyMap.values())
          .sort((a, b) => a.monthKey.localeCompare(b.monthKey))
          .slice(-6)
          .map((b) => ({
            ...b,
            purchases: Math.round(b.purchases * 100) / 100,
            farmerPurchases: Math.round(b.farmerPurchases * 100) / 100,
            vendorSales: Math.round(b.vendorSales * 100) / 100,
            customerSales: Math.round(b.customerSales * 100) / 100,
            totalSales: Math.round(b.totalSales * 100) / 100,
          }));

        return {
          totalFarmers,
          totalVendors,
          totalCustomers,
          totalPurchasesCount,
          totalSalesCount,
          availableInventory,
          totalPurchaseValue,
          totalSalesValue,
          expectedReceivables: totalReceivables,
          expectedPayables: totalPayables,
          amountReceived,
          amountPaid,
          grossProfit: cogsComplete ? profitMetrics.grossProfit : null,
          marginPercentage: cogsComplete ? profitMetrics.marginPercentage : null,
          netOutstanding,
          totalCogs: cogsComplete ? totalCogs : null,
          cogsComplete,
          monthlyComparison,
        };
      }, [enrichedFarmers, enrichedVendors, enrichedCustomers, enrichedPurchases, enrichedVendorSales, enrichedCustomerSales, inventory, inventoryWithSales, ledger]);

      const refreshPortalData = useCallback(async () => {
        const opts = { force: true };
        await Promise.allSettled([
          refreshProfile(null, opts),
          refreshDashboard(opts),
          refreshFarmers(opts),
          refreshPurchases(opts),
          refreshVendors(opts),
          refreshInventory(opts),
          refreshLedger(opts),
          refreshNotifications(opts),
          refreshVendorSales(opts),
          refreshConfirmations(opts),
          refreshCustomers(opts),
          refreshCustomerSales(opts),
        ]);
      }, [
        refreshProfile,
        refreshDashboard,
        refreshFarmers,
        refreshPurchases,
        refreshVendors,
        refreshInventory,
        refreshLedger,
        refreshNotifications,
        refreshVendorSales,
        refreshConfirmations,
        refreshCustomers,
        refreshCustomerSales,
      ]);

      const effectiveLoadingStates = token ? loadingStates : ALL_IDLE_STATES;

      const value = useMemo(() => ({
        profile,
        updateProfile,
        updateBusinessLocation,
        refreshProfile,
        dashboardData,
        isDashboardLoading: effectiveLoadingStates.dashboard,
        loadingStates: effectiveLoadingStates,
        hasLoadedLists,
        refreshDashboard,
        farmers: enrichedFarmers,
        rawFarmers: farmers,
        refreshFarmers,
        addFarmer,
        updateFarmer,
        deleteFarmer,
        vendors: enrichedVendors,
        rawVendors: vendors,
        refreshVendors,
        addVendor,
        updateVendor,
        deleteVendor,
        customers: enrichedCustomers,
        rawCustomers: customers,
        refreshCustomers,
        addCustomer,
        updateCustomer,
        deleteCustomer,
        purchases: enrichedPurchases,
        rawPurchases: purchases,
        refreshPurchases,
        createPurchase,
        updatePurchase,
        deletePurchase,
        vendorSales: enrichedVendorSales,
        rawVendorSales: vendorSales,
        refreshVendorSales,
        createVendorSale,
        updateVendorSale,
        deleteVendorSale,
        customerSales: enrichedCustomerSales,
        rawCustomerSales: customerSales,
        refreshCustomerSales,
        createCustomerSale,
        updateCustomerSale,
        deleteCustomerSale,
        inventory: inventoryWithSales,
        addInventoryBatch,
        updateInventoryBatch,
        deleteInventoryBatch,
        refreshInventory,
        confirmations,
        confirmTransaction,
        rejectTransaction,
        refreshConfirmations,
        ledger,
        ledgerSummary,
        addLedgerEntry,
        updateLedgerEntry,
        deleteLedgerEntry,
        settleLedgerEntry,
        refreshLedger,
        notifications,
        addNotification,
        markNotificationAsRead,
        markAllNotificationsAsRead,
        deleteNotification,
        refreshNotifications,
        dashboardMetrics,
        refreshPortalData,
      }), [
        profile,
        updateProfile,
        updateBusinessLocation,
        refreshProfile,
        dashboardData,
        effectiveLoadingStates,
        hasLoadedLists,
        refreshDashboard,
        enrichedFarmers,
        farmers,
        refreshFarmers,
        addFarmer,
        updateFarmer,
        deleteFarmer,
        enrichedVendors,
        vendors,
        refreshVendors,
        addVendor,
        updateVendor,
        deleteVendor,
        enrichedCustomers,
        customers,
        refreshCustomers,
        addCustomer,
        updateCustomer,
        deleteCustomer,
        enrichedPurchases,
        purchases,
        refreshPurchases,
        createPurchase,
        updatePurchase,
        deletePurchase,
        enrichedVendorSales,
        vendorSales,
        refreshVendorSales,
        createVendorSale,
        updateVendorSale,
        deleteVendorSale,
        enrichedCustomerSales,
        customerSales,
        refreshCustomerSales,
        createCustomerSale,
        updateCustomerSale,
        deleteCustomerSale,
        inventoryWithSales,
        addInventoryBatch,
        updateInventoryBatch,
        deleteInventoryBatch,
        refreshInventory,
        confirmations,
        confirmTransaction,
        rejectTransaction,
        refreshConfirmations,
        ledger,
        ledgerSummary,
        addLedgerEntry,
        updateLedgerEntry,
        deleteLedgerEntry,
        settleLedgerEntry,
        refreshLedger,
        notifications,
        addNotification,
        markNotificationAsRead,
        markAllNotificationsAsRead,
        deleteNotification,
        refreshNotifications,
        dashboardMetrics,
        refreshPortalData,
      ]);

      return <MiddlemanContext.Provider value={value}>{children}</MiddlemanContext.Provider>;
    };

    export default MiddlemanProvider;
