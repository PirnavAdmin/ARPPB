import { createContext, useState, useCallback, useMemo, useEffect, useRef } from 'react';
import { useLocation } from 'react-router-dom';
import dayjs from 'dayjs';
import { toast } from 'sonner';
import { useAuth } from '../hooks/useAuth';
import { clearVendorScopedStorage, resolveVendorOwnerKey } from './AuthContext';
import { INITIAL_VENDOR_PROFILE } from '../data/mockNotifications';
import {
  fetchVendorProfile,
  fetchVendorBankDetails,
  mapVendorDtoToProfile,
} from '../services/profileService';
import {
  STORAGE_KEYS,
  DEFAULT_CONVERSION_MAPPINGS,
  VALID_ORDER_TRANSITIONS,
} from '../utils/constants';
import { readStorage, writeStorage } from '../services/api';
import { generateNextId, generateBatchNumber } from '../utils/generateTransactionId';
import {
  round2,
  safeNumber,
  calculatePurchaseTotals,
  calculateProcessingMetrics,
  calculateProfitMargin,
  calculateSalesTotals,
} from '../utils/calculations';
import { confirmationService } from '../services/confirmationService';
import {
  fetchVendorDashboardOtpConfirmationsApi,
  verifyVendorDashboardOtpApi,
  fetchVendorFarmersApi,
  fetchVendorFarmerByIdApi,
  createVendorFarmerApi,
  updateVendorFarmerApi,
  updateVendorFarmerStatusApi,
  fetchVendorMiddlemenApi,
  fetchVendorMiddlemanByIdApi,
  createVendorMiddlemanApi,
  updateVendorMiddlemanApi,
  updateVendorMiddlemanStatusApi,
  fetchVendorCustomersApi,
  fetchVendorCustomerByIdApi,
  createVendorCustomerApi,
  updateVendorCustomerApi,
  updateVendorCustomerStatusApi,
  fetchVendorRawMaterialsApi,
  fetchVendorRawMaterialMovementsApi,
  fetchVendorProcessingBatchesApi,
  createVendorProcessingBatchApi,
  fetchVendorFinishedProductsApi,
  createVendorFinishedProductApi,
  updateVendorFinishedProductApi,
  adjustVendorFinishedProductStockApi,
  updateVendorFinishedProductStatusApi,
  fetchVendorSalesBatchesApi,
  fetchVendorSalesApi,
  createVendorSaleApi,
  updateVendorSaleApi,
  deleteVendorSaleApi,
  submitVendorSaleApi,
  fetchVendorOrdersApi,
  updateVendorOrderStatusApi,
  cancelVendorOrderApi,
  fetchVendorConfirmationsApi,
  createVendorConfirmationApi,
  verifyVendorConfirmationOtpApi,
  resendVendorConfirmationOtpApi,
  fetchVendorLedgerApi,
  payVendorSupplierApi,
  recordVendorCustomerReceiptApi,
  settleVendorLedgerEntryApi,
  fetchVendorNotificationsApi,
  markVendorNotificationReadApi,
  markAllVendorNotificationsReadApi,
  deleteVendorNotificationApi,
  fetchVendorPurchasesApi,
  createVendorPurchaseApi,
} from '../services/vendorApiService';

export const VendorContext = createContext(null);

const VENDOR_STORAGE_PURGE_VERSION = 'arppb_vendor_storage_purged_v3';

// Clear out legacy mock data saved in localStorage so only live database records display
if (typeof window !== 'undefined') {
  try {
    if (localStorage.getItem(VENDOR_STORAGE_PURGE_VERSION) !== 'true') {
      [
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
      ].forEach((k) => localStorage.removeItem(k));
      localStorage.setItem(VENDOR_STORAGE_PURGE_VERSION, 'true');
    }
  } catch {
    // ignore
  }
}

const EMPTY_LIST = [];
const VENDOR_ACTIVE_OWNER_KEY = 'arppb_vendor_active_owner_v1';

function dedupePartnerRecords(list = [], codeField = 'id') {
  if (!Array.isArray(list)) return [];
  const seenCodes = new Set();
  const seenMobiles = new Set();
  const result = [];
  for (const item of list) {
    if (!item || typeof item !== 'object') continue;
    const codeKey = String(item[codeField] || item.id || '').trim().toLowerCase();
    const mobileDigits = String(item.mobileNumber || '').replace(/\D/g, '').slice(-10);
    if (codeKey && seenCodes.has(codeKey)) continue;
    if (mobileDigits.length === 10 && seenMobiles.has(mobileDigits)) continue;
    if (codeKey) seenCodes.add(codeKey);
    if (mobileDigits.length === 10) seenMobiles.add(mobileDigits);
    result.push(item);
  }
  return result;
}

export function VendorProvider({ children }) {
  const { isAuthenticated, role, user, token, updateVendorProfile } = useAuth();
  const vendorOwnerKey =
    isAuthenticated && role === 'vendor'
      ? resolveVendorOwnerKey(user, token)
      : null;

  const canHydrateVendorStorage = (() => {
    if (!vendorOwnerKey || typeof window === 'undefined') return false;
    try {
      return window.localStorage.getItem(VENDOR_ACTIVE_OWNER_KEY) === vendorOwnerKey;
    } catch {
      return false;
    }
  })();

  const readScopedStorage = (key, fallback) =>
    canHydrateVendorStorage ? readStorage(key, fallback) : fallback;

  const [farmers, setFarmers] = useState(() =>
    readScopedStorage(STORAGE_KEYS.FARMERS, EMPTY_LIST)
  );
  const [middlemen, setMiddlemen] = useState(() =>
    readScopedStorage(STORAGE_KEYS.MIDDLEMEN, EMPTY_LIST)
  );
  const [customers, setCustomers] = useState(() =>
    readScopedStorage(STORAGE_KEYS.CUSTOMERS, EMPTY_LIST)
  );
  const [purchases, setPurchases] = useState(() =>
    readScopedStorage(STORAGE_KEYS.PURCHASES, EMPTY_LIST)
  );
  const [inventory, setInventory] = useState(() =>
    readScopedStorage(STORAGE_KEYS.INVENTORY, EMPTY_LIST)
  );
  const [stockMovements, setStockMovements] = useState(() =>
    readScopedStorage(STORAGE_KEYS.STOCK_MOVEMENTS, EMPTY_LIST)
  );
  const [processingRecords, setProcessingRecords] = useState(() =>
    readScopedStorage(STORAGE_KEYS.PROCESSING, EMPTY_LIST)
  );
  const [products, setProducts] = useState(() =>
    readScopedStorage(STORAGE_KEYS.PRODUCTS, EMPTY_LIST)
  );
  const [productBatches, setProductBatches] = useState(() =>
    readScopedStorage(STORAGE_KEYS.PRODUCT_BATCHES, EMPTY_LIST)
  );
  const [sales, setSales] = useState(() =>
    readScopedStorage(STORAGE_KEYS.SALES, EMPTY_LIST)
  );
  const [orders, setOrders] = useState(() =>
    readScopedStorage(STORAGE_KEYS.ORDERS, EMPTY_LIST)
  );
  const [confirmations, setConfirmations] = useState(() =>
    readScopedStorage(STORAGE_KEYS.CONFIRMATIONS, EMPTY_LIST)
  );
  const [ledger, setLedger] = useState(() =>
    readScopedStorage(STORAGE_KEYS.LEDGER, EMPTY_LIST)
  );
  const [notifications, setNotifications] = useState(() =>
    readScopedStorage(STORAGE_KEYS.NOTIFICATIONS, EMPTY_LIST)
  );
  const [conversionMappings, setConversionMappings] = useState(() =>
    readStorage(STORAGE_KEYS.CONVERSION_MAPPINGS, DEFAULT_CONVERSION_MAPPINGS)
  );
  const [isVendorDataLoading, setIsVendorDataLoading] = useState(false);
  const [partnerDirectoryState, setPartnerDirectoryState] = useState({
    farmers: { loading: false, error: null },
    middlemen: { loading: false, error: null },
    customers: { loading: false, error: null },
  });

  const activeVendorKeyRef = useRef(vendorOwnerKey);
  const prevVendorKeyRef = useRef(vendorOwnerKey);
  const fetchSeqRef = useRef(0);

  const resetVendorInMemoryState = useCallback(() => {
    setFarmers(EMPTY_LIST);
    setMiddlemen(EMPTY_LIST);
    setCustomers(EMPTY_LIST);
    setPurchases(EMPTY_LIST);
    setInventory(EMPTY_LIST);
    setStockMovements(EMPTY_LIST);
    setProcessingRecords(EMPTY_LIST);
    setProducts(EMPTY_LIST);
    setProductBatches(EMPTY_LIST);
    setSales(EMPTY_LIST);
    setOrders(EMPTY_LIST);
    setConfirmations(EMPTY_LIST);
    setLedger(EMPTY_LIST);
    setNotifications(EMPTY_LIST);
    setPartnerDirectoryState({
      farmers: { loading: false, error: null },
      middlemen: { loading: false, error: null },
      customers: { loading: false, error: null },
    });
  }, []);

  // Sync helpers
  const updateStateAndStorage = (setter, key, updater) => {
    setter((prev) => {
      const next = typeof updater === 'function' ? updater(prev) : updater;
      writeStorage(key, next);
      return next;
    });
  };

  const location = useLocation();
  const currentPathname = location?.pathname || '';
  const isVendorRoute = currentPathname.startsWith('/vendor');
  const isCustomerRoute = currentPathname.startsWith('/customer');

  const refreshFarmersDirectory = useCallback(async () => {
    const targetKey = activeVendorKeyRef.current;
    if (!targetKey) return [];
    setPartnerDirectoryState((prev) => ({
      ...prev,
      farmers: { loading: true, error: null },
    }));
    try {
      const farmersList = await fetchVendorFarmersApi({}, { throwOnError: true });
      if (activeVendorKeyRef.current !== targetKey) return [];
      const deduped = dedupePartnerRecords(farmersList, 'farmerCode');
      updateStateAndStorage(setFarmers, STORAGE_KEYS.FARMERS, deduped);
      setPartnerDirectoryState((prev) => ({
        ...prev,
        farmers: { loading: false, error: null },
      }));
      return deduped;
    } catch (err) {
      if (activeVendorKeyRef.current === targetKey) {
        setPartnerDirectoryState((prev) => ({
          ...prev,
          farmers: {
            loading: false,
            error: err?.message || 'Unable to load registered farmers.',
          },
        }));
      }
      return null;
    }
  }, []);

  const refreshMiddlemenDirectory = useCallback(async () => {
    const targetKey = activeVendorKeyRef.current;
    if (!targetKey) return [];
    setPartnerDirectoryState((prev) => ({
      ...prev,
      middlemen: { loading: true, error: null },
    }));
    try {
      const middlemenList = await fetchVendorMiddlemenApi({}, { throwOnError: true });
      if (activeVendorKeyRef.current !== targetKey) return [];
      const deduped = dedupePartnerRecords(middlemenList, 'middlemanCode');
      updateStateAndStorage(setMiddlemen, STORAGE_KEYS.MIDDLEMEN, deduped);
      setPartnerDirectoryState((prev) => ({
        ...prev,
        middlemen: { loading: false, error: null },
      }));
      return deduped;
    } catch (err) {
      if (activeVendorKeyRef.current === targetKey) {
        setPartnerDirectoryState((prev) => ({
          ...prev,
          middlemen: {
            loading: false,
            error: err?.message || 'Unable to load registered middlemen.',
          },
        }));
      }
      return null;
    }
  }, []);

  const refreshCustomersDirectory = useCallback(async () => {
    const targetKey = activeVendorKeyRef.current;
    if (!targetKey) return [];
    setPartnerDirectoryState((prev) => ({
      ...prev,
      customers: { loading: true, error: null },
    }));
    try {
      const customersList = await fetchVendorCustomersApi({}, { throwOnError: true });
      if (activeVendorKeyRef.current !== targetKey) return [];
      const deduped = dedupePartnerRecords(customersList, 'customerCode');
      updateStateAndStorage(setCustomers, STORAGE_KEYS.CUSTOMERS, deduped);
      setPartnerDirectoryState((prev) => ({
        ...prev,
        customers: { loading: false, error: null },
      }));
      return deduped;
    } catch (err) {
      if (activeVendorKeyRef.current === targetKey) {
        setPartnerDirectoryState((prev) => ({
          ...prev,
          customers: {
            loading: false,
            error: err?.message || 'Unable to load registered customers.',
          },
        }));
      }
      return null;
    }
  }, []);

  // Sync Vendor Portal data from backend APIs with strict vendor session isolation & stale-response protection.
  const refreshVendorPortalData = useCallback(async (onlyCatalog = false) => {
    const targetKey = activeVendorKeyRef.current;
    if (!targetKey) return;

    const seq = ++fetchSeqRef.current;
    const isStale = () =>
      fetchSeqRef.current !== seq || activeVendorKeyRef.current !== targetKey;

    if (!onlyCatalog) {
      setIsVendorDataLoading(true);
    }

    try {
      // 1. Core catalog & vendor profile in parallel so navbar/dashboard/products update immediately
      const catalogTasks = [
        fetchVendorRawMaterialsApi().then((rawMaterialsList) => {
          if (!isStale() && Array.isArray(rawMaterialsList)) {
            updateStateAndStorage(setInventory, STORAGE_KEYS.INVENTORY, rawMaterialsList);
          }
          return rawMaterialsList;
        }),
        fetchVendorFinishedProductsApi().then((finishedProductsList) => {
          if (!isStale() && Array.isArray(finishedProductsList)) {
            updateStateAndStorage(setProducts, STORAGE_KEYS.PRODUCTS, finishedProductsList);
          }
          return finishedProductsList;
        }),
        fetchVendorSalesBatchesApi().then((salesBatchesList) => salesBatchesList),
      ];

      const profileTask = onlyCatalog
        ? Promise.resolve()
        : Promise.all([
            fetchVendorProfile().catch(() => null),
            fetchVendorBankDetails().catch(() => null),
          ]).then(([profileDto, bankDto]) => {
            if (isStale() || (!profileDto && !bankDto)) return;
            const merged = {
              ...(profileDto || {}),
              ...(bankDto ? { bankDetails: bankDto } : {}),
            };
            if (Object.keys(merged).length > 0 && typeof updateVendorProfile === 'function') {
              updateVendorProfile(mapVendorDtoToProfile(merged, INITIAL_VENDOR_PROFILE));
            }
          });

      const [, finishedProductsList, salesBatchesList] = await Promise.all(catalogTasks);
      if (isStale()) return;

      if (Array.isArray(salesBatchesList)) {
        const prods = Array.isArray(finishedProductsList) ? finishedProductsList : [];
        const linkedBatches = salesBatchesList.map((batch) => {
          if (batch.productId) return batch;
          const matchingProd = prods.find(
            (p) =>
              String(p.productName || '').trim().toLowerCase() ===
              String(batch.productName || '').trim().toLowerCase()
          );
          return {
            ...batch,
            productId: matchingProd?.id || batch.productId || '',
          };
        });
        updateStateAndStorage(setProductBatches, STORAGE_KEYS.PRODUCT_BATCHES, linkedBatches);
      }

      if (onlyCatalog) {
        await profileTask;
        return;
      }

      // 2. Remaining vendor domain endpoints settle in parallel and update each slice immediately on arrival
      await Promise.allSettled([
        profileTask,
        refreshFarmersDirectory(),
        refreshMiddlemenDirectory(),
        refreshCustomersDirectory(),
        fetchVendorRawMaterialMovementsApi().then((rawMovementsList) => {
          if (!isStale() && Array.isArray(rawMovementsList)) {
            updateStateAndStorage(setStockMovements, STORAGE_KEYS.STOCK_MOVEMENTS, rawMovementsList);
          }
        }),
        fetchVendorProcessingBatchesApi().then((processingList) => {
          if (!isStale() && Array.isArray(processingList)) {
            updateStateAndStorage(setProcessingRecords, STORAGE_KEYS.PROCESSING, processingList);
          }
        }),
        fetchVendorSalesApi().then((salesList) => {
          if (!isStale() && Array.isArray(salesList)) {
            updateStateAndStorage(setSales, STORAGE_KEYS.SALES, salesList);
          }
        }),
        fetchVendorOrdersApi().then((ordersList) => {
          if (!isStale() && Array.isArray(ordersList)) {
            updateStateAndStorage(setOrders, STORAGE_KEYS.ORDERS, ordersList);
          }
        }),
        fetchVendorConfirmationsApi().then((confirmationsList) => {
          if (!isStale() && Array.isArray(confirmationsList)) {
            updateStateAndStorage(setConfirmations, STORAGE_KEYS.CONFIRMATIONS, confirmationsList);
          }
        }),
        fetchVendorLedgerApi().then((ledgerList) => {
          if (!isStale() && Array.isArray(ledgerList)) {
            updateStateAndStorage(setLedger, STORAGE_KEYS.LEDGER, ledgerList);
          }
        }),
        fetchVendorNotificationsApi().then((notificationsList) => {
          if (!isStale() && Array.isArray(notificationsList)) {
            updateStateAndStorage(setNotifications, STORAGE_KEYS.NOTIFICATIONS, notificationsList);
          }
        }),
        fetchVendorPurchasesApi({ pageSize: 200 }).then((backendPurchasesList) => {
          if (!isStale() && Array.isArray(backendPurchasesList)) {
            updateStateAndStorage(setPurchases, STORAGE_KEYS.PURCHASES, backendPurchasesList);
          }
        }),
      ]);
    } catch (err) {
      if (!isStale()) {
        console.warn('[VendorContext] refreshVendorPortalData error:', err);
      }
    } finally {
      if (!isStale()) {
        setIsVendorDataLoading(false);
      }
    }
  }, [
    updateVendorProfile,
    refreshFarmersDirectory,
    refreshMiddlemenDirectory,
    refreshCustomersDirectory,
  ]);

  // Immediately clear stale vendor state & invalidate in-flight requests whenever authenticated vendor changes
  useEffect(() => {
    activeVendorKeyRef.current = vendorOwnerKey;

    if (prevVendorKeyRef.current !== vendorOwnerKey) {
      prevVendorKeyRef.current = vendorOwnerKey;
      fetchSeqRef.current += 1;
      resetVendorInMemoryState();

      if (!vendorOwnerKey) {
        clearVendorScopedStorage();
        setIsVendorDataLoading(false);
      } else {
        let storedOwner = null;
        try {
          storedOwner = window.localStorage.getItem(VENDOR_ACTIVE_OWNER_KEY);
        } catch {
          storedOwner = null;
        }
        if (storedOwner !== vendorOwnerKey) {
          clearVendorScopedStorage();
          try {
            window.localStorage.setItem(VENDOR_ACTIVE_OWNER_KEY, vendorOwnerKey);
          } catch {
            // ignore
          }
        }
      }
    } else if (vendorOwnerKey) {
      try {
        window.localStorage.setItem(VENDOR_ACTIVE_OWNER_KEY, vendorOwnerKey);
      } catch {
        // ignore
      }
    }
  }, [vendorOwnerKey, resetVendorInMemoryState]);

  useEffect(() => {
    if (isVendorRoute && vendorOwnerKey) {
      refreshVendorPortalData(false);
    }
  }, [isVendorRoute, vendorOwnerKey, refreshVendorPortalData]);

  // Notification generator
  const pushNotification = useCallback(
    ({
      category,
      title,
      description,
      transactionId = '',
      priority = 'Medium',
      targetPath = '/vendor/dashboard',
    }) => {
      updateStateAndStorage(setNotifications, STORAGE_KEYS.NOTIFICATIONS, (prev) => {
        const id = generateNextId('NTF-', prev, 'id', 4);
        const entry = {
          id,
          category,
          title,
          description,
          transactionId,
          date: dayjs().format('YYYY-MM-DD hh:mm A'),
          isRead: false,
          priority,
          targetPath,
        };
        return [entry, ...prev];
      });
    },
    []
  );

  // =========================================================================
  // 1. FARMERS CRUD & ENRICHED STATS
  // =========================================================================
  const enrichedFarmers = useMemo(() => {
    return farmers.map((f) => {
      const isMatch = (p) => {
        if (p.supplierCategory && p.supplierCategory !== 'Farmer') return false;
        if (p.paymentStatus === 'Cancelled' || p.status === 'Cancelled' || p.status === 'Draft') return false;
        const pSuppId = String(p.supplierId || '').trim().toLowerCase();
        const pSuppRaw = String(p.supplierRawId || '').trim().toLowerCase();
        const fId = String(f.id || '').trim().toLowerCase();
        const fRawId = String(f.rawId || '').trim().toLowerCase();
        const fCode = String(f.farmerCode || '').trim().toLowerCase();
        const fName = String(f.farmerName || f.fullName || f.name || '').trim().toLowerCase();
        const pSuppName = String(p.supplierName || '').trim().toLowerCase();
        if (fRawId && pSuppRaw && fRawId === pSuppRaw) return true;
        if (pSuppId && (pSuppId === fId || (fCode && pSuppId === fCode) || (fRawId && pSuppId === fRawId))) return true;
        if (pSuppName && fName && pSuppName === fName) return true;
        return false;
      };

      const farmerPurchases = purchases.filter(isMatch);
      const totalPurchases = farmerPurchases.length > 0 ? farmerPurchases.length : safeNumber(f.totalPurchases, 0);
      const totalQuantity = farmerPurchases.length > 0
        ? round2(farmerPurchases.reduce((sum, p) => sum + safeNumber(p.quantity, 0), 0))
        : round2(safeNumber(f.totalPurchaseQuantity ?? f.totalQuantity, 0));
      const totalPurchaseValue = farmerPurchases.length > 0
        ? round2(farmerPurchases.reduce((sum, p) => sum + safeNumber(p.totalAmount, 0), 0))
        : round2(safeNumber(f.totalPurchaseAmount ?? f.totalPurchaseValue, 0));
      const totalPaid = farmerPurchases.length > 0
        ? round2(
            farmerPurchases.reduce(
              (sum, p) =>
                sum +
                safeNumber(
                  p.paidAmount ?? (safeNumber(p.totalAmount, 0) - safeNumber(p.dueAmount, 0)),
                  0
                ),
              0
            )
          )
        : round2(
            safeNumber(
              f.totalPaid ?? (safeNumber(f.totalPurchaseAmount, 0) - safeNumber(f.dueAmount, 0)),
              0
            )
          );
      const pendingPayables = Math.max(0, round2(totalPurchaseValue - totalPaid));
      return {
        ...f,
        totalPurchases,
        totalQuantity,
        totalPurchaseValue,
        totalPaid,
        pendingPayables,
      };
    });
  }, [farmers, purchases]);

  const fetchFarmerDetails = useCallback(
    async (id) => {
      if (!id) return null;
      try {
        const detailed = await fetchVendorFarmerByIdApi(id);
        if (detailed) {
          updateStateAndStorage(setFarmers, STORAGE_KEYS.FARMERS, (prev = []) => {
            const targetKey = String(id).toLowerCase();
            const exists = prev.some(
              (f) =>
                String(f.id).toLowerCase() === targetKey ||
                String(f.farmerCode).toLowerCase() === targetKey ||
                String(f.rawId) === String(id)
            );
            if (exists) {
              return prev.map((f) =>
                String(f.id).toLowerCase() === targetKey ||
                String(f.farmerCode).toLowerCase() === targetKey ||
                String(f.rawId) === String(id)
                  ? { ...f, ...detailed }
                  : f
              );
            }
            return [detailed, ...prev];
          });
          return detailed;
        }
      } catch (err) {
        console.warn('Failed to fetch farmer details:', err);
      }
      return (
        farmers.find(
          (f) =>
            f.id === id ||
            f.farmerCode === id ||
            String(f.rawId) === String(id)
        ) || null
      );
    },
    [farmers]
  );

  const addFarmer = useCallback(
    async (payload) => {
      try {
        const created = await createVendorFarmerApi(payload);
        if (!created) throw new Error('Backend did not return the created farmer record.');
        updateStateAndStorage(setFarmers, STORAGE_KEYS.FARMERS, (prev) => [
          created,
          ...prev.filter((f) => f.id !== created.id && String(f.rawId) !== String(created.rawId)),
        ]);
        toast.success(`Farmer ${created.farmerName || payload.farmerName} registered successfully.`);
        return created;
      } catch (err) {
        toast.error(err?.message || 'Failed to register farmer.');
        throw err;
      }
    },
    []
  );

  const updateFarmer = useCallback(
    async (id, payload) => {
      const targetFarmer = farmers.find(
        (f) => f.id === id || f.farmerCode === id || String(f.rawId) === String(id)
      );
      const targetId = targetFarmer?.farmerCode || targetFarmer?.rawId || payload?.rawId || id;
      const mergedInput = { ...targetFarmer, ...payload, rawId: targetFarmer?.rawId };
      try {
        const res = await updateVendorFarmerApi(targetId, mergedInput);
        if (!res) throw new Error('Backend did not return the updated farmer record.');
        const merged = { ...mergedInput, ...res };
        updateStateAndStorage(setFarmers, STORAGE_KEYS.FARMERS, (prev) =>
          prev.map((f) =>
            f.id === id || f.farmerCode === id || String(f.rawId) === String(id) ? merged : f
          )
        );
        toast.success(`Farmer ${merged.farmerName || id} updated successfully.`);
        return merged;
      } catch (err) {
        toast.error(err?.message || 'Failed to update farmer.');
        throw err;
      }
    },
    [farmers]
  );

  const toggleFarmerStatus = useCallback(async (id) => {
    const targetFarmer = farmers.find(
      (f) => f.id === id || f.farmerCode === id || String(f.rawId) === String(id)
    );
    const targetId = targetFarmer?.farmerCode || targetFarmer?.rawId || id;
    const nextStatus = targetFarmer?.status === 'Active' ? 'Inactive' : 'Active';
    try {
      await updateVendorFarmerStatusApi(targetId, nextStatus);
      updateStateAndStorage(setFarmers, STORAGE_KEYS.FARMERS, (prev) =>
        prev.map((f) =>
          f.id === id || f.farmerCode === id || String(f.rawId) === String(id)
            ? { ...f, status: nextStatus }
            : f
        )
      );
      toast.success(`Farmer ${id} marked as ${nextStatus}.`);
    } catch (err) {
      toast.error(err?.message || 'Failed to update farmer status.');
    }
  }, [farmers]);

  const deleteFarmer = useCallback(async (id) => {
    // Backend preserves partner audit history via Inactive status rather than hard delete
    const targetFarmer = farmers.find(
      (f) => f.id === id || f.farmerCode === id || String(f.rawId) === String(id)
    );
    if (targetFarmer && targetFarmer.status === 'Active') {
      await toggleFarmerStatus(id);
    } else {
      toast.info(`Farmer ${id} is already inactive.`);
    }
  }, [farmers, toggleFarmerStatus]);

  // =========================================================================
  // 2. MIDDLEMEN CRUD & ENRICHED STATS
  // =========================================================================
  const enrichedMiddlemen = useMemo(() => {
    return middlemen.map((m) => {
      const isMatch = (p) => {
        if (p.supplierCategory && p.supplierCategory !== 'Middleman') return false;
        if (p.paymentStatus === 'Cancelled' || p.status === 'Cancelled' || p.status === 'Draft') return false;
        const pSuppId = String(p.supplierId || '').trim().toLowerCase();
        const pSuppRaw = String(p.supplierRawId || '').trim().toLowerCase();
        const mId = String(m.id || '').trim().toLowerCase();
        const mRawId = String(m.rawId || '').trim().toLowerCase();
        const mCode = String(m.middlemanCode || m.code || '').trim().toLowerCase();
        const mBiz = String(m.businessName || '').trim().toLowerCase();
        const mOwner = String(m.ownerName || m.fullName || '').trim().toLowerCase();
        const pSuppName = String(p.supplierName || '').trim().toLowerCase();
        if (mRawId && pSuppRaw && mRawId === pSuppRaw) return true;
        if (pSuppId && (pSuppId === mId || (mCode && pSuppId === mCode) || (mRawId && pSuppId === mRawId))) return true;
        if (pSuppName && ((mBiz && pSuppName === mBiz) || (mOwner && pSuppName === mOwner))) return true;
        return false;
      };

      const midPurchases = purchases.filter(isMatch);
      const totalPurchases = midPurchases.length > 0 ? midPurchases.length : safeNumber(m.totalPurchases, 0);
      const totalQuantity = midPurchases.length > 0
        ? round2(midPurchases.reduce((sum, p) => sum + safeNumber(p.quantity, 0), 0))
        : round2(safeNumber(m.totalQuantityProcured ?? m.totalQuantity, 0));
      const purchaseValue = midPurchases.length > 0
        ? round2(midPurchases.reduce((sum, p) => sum + safeNumber(p.totalAmount, 0), 0))
        : round2(safeNumber(m.totalPurchaseAmount ?? m.purchaseValue, 0));
      const totalPaid = midPurchases.length > 0
        ? round2(
            midPurchases.reduce(
              (sum, p) =>
                sum +
                safeNumber(
                  p.paidAmount ?? (safeNumber(p.totalAmount, 0) - safeNumber(p.dueAmount, 0)),
                  0
                ),
              0
            )
          )
        : round2(
            safeNumber(
              m.totalPaid ?? (safeNumber(m.totalPurchaseAmount, 0) - safeNumber(m.dueAmount, 0)),
              0
            )
          );
      const outstandingPayables = Math.max(
        0,
        round2(safeNumber(m.openingBalance, 0) + purchaseValue - totalPaid)
      );
      return {
        ...m,
        totalPurchases,
        totalQuantity,
        purchaseValue,
        totalPaid,
        outstandingPayables,
      };
    });
  }, [middlemen, purchases]);

  const fetchMiddlemanDetails = useCallback(
    async (id) => {
      if (!id) return null;
      try {
        const detailed = await fetchVendorMiddlemanByIdApi(id);
        if (detailed) {
          updateStateAndStorage(setMiddlemen, STORAGE_KEYS.MIDDLEMEN, (prev = []) => {
            const targetKey = String(id).toLowerCase();
            const exists = prev.some(
              (m) =>
                String(m.id).toLowerCase() === targetKey ||
                String(m.middlemanCode).toLowerCase() === targetKey ||
                String(m.rawId) === String(id)
            );
            if (exists) {
              return prev.map((m) =>
                String(m.id).toLowerCase() === targetKey ||
                String(m.middlemanCode).toLowerCase() === targetKey ||
                String(m.rawId) === String(id)
                  ? { ...m, ...detailed }
                  : m
              );
            }
            return [detailed, ...prev];
          });
          return detailed;
        }
      } catch (err) {
        console.warn('Failed to fetch middleman details:', err);
      }
      return (
        middlemen.find(
          (m) =>
            m.id === id ||
            m.middlemanCode === id ||
            String(m.rawId) === String(id)
        ) || null
      );
    },
    [middlemen]
  );

  const addMiddleman = useCallback(
    async (payload) => {
      try {
        const created = await createVendorMiddlemanApi({
          ...payload,
          openingBalance: safeNumber(payload.openingBalance, 0),
        });
        if (!created) throw new Error('Backend did not return the created middleman record.');
        updateStateAndStorage(setMiddlemen, STORAGE_KEYS.MIDDLEMEN, (prev) => [
          created,
          ...prev.filter((m) => m.id !== created.id && String(m.rawId) !== String(created.rawId)),
        ]);
        toast.success(`Middleman ${created.businessName || payload.businessName} registered successfully.`);
        return created;
      } catch (err) {
        toast.error(err?.message || 'Failed to register middleman.');
        throw err;
      }
    },
    []
  );

  const updateMiddleman = useCallback(
    async (id, payload) => {
      const targetMid = middlemen.find(
        (m) => m.id === id || m.middlemanCode === id || String(m.rawId) === String(id)
      );
      const targetId = targetMid?.middlemanCode || targetMid?.rawId || payload?.rawId || id;
      const mergedInput = { ...targetMid, ...payload, rawId: targetMid?.rawId };
      try {
        const res = await updateVendorMiddlemanApi(targetId, mergedInput);
        if (!res) throw new Error('Backend did not return the updated middleman record.');
        const merged = { ...mergedInput, ...res };
        updateStateAndStorage(setMiddlemen, STORAGE_KEYS.MIDDLEMEN, (prev) =>
          prev.map((m) =>
            m.id === id || m.middlemanCode === id || String(m.rawId) === String(id) ? merged : m
          )
        );
        toast.success(`Middleman ${merged.businessName || id} updated successfully.`);
        return merged;
      } catch (err) {
        toast.error(err?.message || 'Failed to update middleman.');
        throw err;
      }
    },
    [middlemen]
  );

  const toggleMiddlemanStatus = useCallback(async (id) => {
    const targetMid = middlemen.find(
      (m) => m.id === id || m.middlemanCode === id || String(m.rawId) === String(id)
    );
    const targetId = targetMid?.middlemanCode || targetMid?.rawId || id;
    const nextStatus = targetMid?.status === 'Active' ? 'Inactive' : 'Active';
    try {
      await updateVendorMiddlemanStatusApi(targetId, nextStatus);
      updateStateAndStorage(setMiddlemen, STORAGE_KEYS.MIDDLEMEN, (prev) =>
        prev.map((m) =>
          m.id === id || m.middlemanCode === id || String(m.rawId) === String(id)
            ? { ...m, status: nextStatus }
            : m
        )
      );
      toast.success(`Middleman ${id} marked as ${nextStatus}.`);
    } catch (err) {
      toast.error(err?.message || 'Failed to update middleman status.');
    }
  }, [middlemen]);

  const deleteMiddleman = useCallback(async (id) => {
    const targetMid = middlemen.find(
      (m) => m.id === id || m.middlemanCode === id || String(m.rawId) === String(id)
    );
    if (targetMid && targetMid.status === 'Active') {
      await toggleMiddlemanStatus(id);
    } else {
      toast.info(`Middleman ${id} is already inactive.`);
    }
  }, [middlemen, toggleMiddlemanStatus]);

  // =========================================================================
  // 3. CUSTOMERS CRUD & ENRICHED STATS
  // =========================================================================
  const enrichedCustomers = useMemo(() => {
    return customers.map((c) => {
      const isMatchCust = (partyId, partyName = '', partyUserId = null) => {
        const pStr = String(partyId || '').trim().toLowerCase();
        const pUidStr = String(partyUserId || '').trim().toLowerCase();
        const idStr = String(c.id || '').trim().toLowerCase();
        const rawIdStr = String(c.rawId || '').trim().toLowerCase();
        const codeStr = String(c.customerCode || c.code || '').trim().toLowerCase();
        const nameStr = String(c.customerName || c.name || '').trim().toLowerCase();
        const bizStr = String(c.businessName || '').trim().toLowerCase();
        const rName = String(partyName || '').trim().toLowerCase();

        if (pStr && (pStr === idStr || (codeStr && pStr === codeStr))) return true;
        if (rawIdStr && pUidStr && pUidStr === rawIdStr && (!pStr || pStr === codeStr || pStr === idStr)) return true;
        if (rName && ((nameStr && rName === nameStr) || (bizStr && rName === bizStr))) return true;
        return false;
      };

      const custOrders = orders.filter(
        (o) =>
          o.orderStatus !== 'Draft' &&
          (isMatchCust(o.customerId, o.customerName, o.customerUserId) || o.customerId === c.id)
      );
      const custSales = sales.filter(
        (s) =>
          (isMatchCust(s.customerId, s.customerName, s.customerUserId) || s.customerId === c.id) &&
          s.salesStatus !== 'Cancelled' &&
          s.orderStatus !== 'Cancelled' &&
          s.salesStatus !== 'Draft' &&
          s.orderStatus !== 'Draft'
      );
      const activeNonCancelledOrders = custOrders.filter((o) => o.orderStatus !== 'Cancelled');
      const totalOrders = activeNonCancelledOrders.length || safeNumber(c.totalOrders, 0);
      const completedOrders = activeNonCancelledOrders.filter(
        (o) => o.orderStatus === 'Completed' || o.orderStatus === 'Delivered'
      ).length;
      const pendingOrders = activeNonCancelledOrders.filter(
        (o) => o.orderStatus !== 'Completed' && o.orderStatus !== 'Delivered'
      ).length;
      const totalPurchaseValue = custSales.length > 0
        ? round2(custSales.reduce((sum, s) => sum + safeNumber(s.totalAmount, 0), 0))
        : round2(safeNumber(c.totalSalesAmount ?? c.totalPurchaseValue, 0));
      const totalAmountReceived = custSales.length > 0
        ? round2(
            custSales.reduce(
              (sum, s) => sum + safeNumber(s.receivedAmount ?? s.amountReceived, 0),
              0
            )
          )
        : round2(
            safeNumber(
              c.totalAmountReceived ??
                (safeNumber(c.totalSalesAmount, 0) - safeNumber(c.receivableAmount, 0)),
              0
            )
          );
      const outstandingReceivables = custSales.length > 0
        ? Math.max(
            0,
            round2(safeNumber(c.openingBalance, 0) + totalPurchaseValue - totalAmountReceived)
          )
        : Math.max(
            0,
            round2(safeNumber(c.receivableAmount ?? c.outstandingReceivables, 0))
          );
      return {
        ...c,
        totalOrders,
        completedOrders,
        pendingOrders,
        totalPurchaseValue,
        totalAmountReceived,
        outstandingReceivables,
      };
    });
  }, [customers, orders, sales]);

  const fetchCustomerDetails = useCallback(
    async (id) => {
      if (!id) return null;
      try {
        const detailed = await fetchVendorCustomerByIdApi(id);
        if (detailed) {
          updateStateAndStorage(setCustomers, STORAGE_KEYS.CUSTOMERS, (prev = []) => {
            const targetKey = String(id).toLowerCase();
            const exists = prev.some(
              (c) =>
                String(c.id).toLowerCase() === targetKey ||
                String(c.customerCode).toLowerCase() === targetKey ||
                String(c.rawId) === String(id)
            );
            if (exists) {
              return prev.map((c) =>
                String(c.id).toLowerCase() === targetKey ||
                String(c.customerCode).toLowerCase() === targetKey ||
                String(c.rawId) === String(id)
                  ? { ...c, ...detailed }
                  : c
              );
            }
            return [detailed, ...prev];
          });
          return detailed;
        }
      } catch (err) {
        console.warn('Failed to fetch customer details:', err);
      }
      return (
        customers.find(
          (c) =>
            c.id === id ||
            c.customerCode === id ||
            String(c.rawId) === String(id)
        ) || null
      );
    },
    [customers]
  );

  const addCustomer = useCallback(
    async (payload) => {
      try {
        const created = await createVendorCustomerApi({
          ...payload,
          creditLimit: safeNumber(payload.creditLimit, 0),
          openingBalance: safeNumber(payload.openingBalance, 0),
        });
        if (!created) throw new Error('Backend did not return the created customer record.');
        updateStateAndStorage(setCustomers, STORAGE_KEYS.CUSTOMERS, (prev) => [
          created,
          ...prev.filter((c) => c.id !== created.id && String(c.rawId) !== String(created.rawId)),
        ]);
        toast.success(`Customer ${created.customerName || payload.customerName} registered successfully.`);
        return created;
      } catch (err) {
        toast.error(err?.message || 'Failed to register customer.');
        throw err;
      }
    },
    []
  );

  const updateCustomer = useCallback(
    async (id, payload) => {
      const targetCust = customers.find(
        (c) => c.id === id || c.customerCode === id || String(c.rawId) === String(id)
      );
      const targetId = targetCust?.customerCode || targetCust?.rawId || payload?.rawId || id;
      const mergedInput = { ...targetCust, ...payload, rawId: targetCust?.rawId };
      try {
        const res = await updateVendorCustomerApi(targetId, mergedInput);
        if (!res) throw new Error('Backend did not return the updated customer record.');
        const merged = { ...mergedInput, ...res };
        updateStateAndStorage(setCustomers, STORAGE_KEYS.CUSTOMERS, (prev) =>
          prev.map((c) =>
            c.id === id || c.customerCode === id || String(c.rawId) === String(id) ? merged : c
          )
        );
        toast.success(`Customer ${merged.customerName || id} updated successfully.`);
        return merged;
      } catch (err) {
        toast.error(err?.message || 'Failed to update customer.');
        throw err;
      }
    },
    [customers]
  );

  const toggleCustomerStatus = useCallback(async (id) => {
    const targetCust = customers.find(
      (c) => c.id === id || c.customerCode === id || String(c.rawId) === String(id)
    );
    const targetId = targetCust?.customerCode || targetCust?.rawId || id;
    const nextStatus = targetCust?.status === 'Active' ? 'Inactive' : 'Active';
    try {
      await updateVendorCustomerStatusApi(targetId, nextStatus);
      updateStateAndStorage(setCustomers, STORAGE_KEYS.CUSTOMERS, (prev) =>
        prev.map((c) =>
          c.id === id || c.customerCode === id || String(c.rawId) === String(id)
            ? { ...c, status: nextStatus }
            : c
        )
      );
      toast.success(`Customer ${id} marked as ${nextStatus}.`);
    } catch (err) {
      toast.error(err?.message || 'Failed to update customer status.');
    }
  }, [customers]);

  const deleteCustomer = useCallback(async (id) => {
    const targetCust = customers.find(
      (c) => c.id === id || c.customerCode === id || String(c.rawId) === String(id)
    );
    if (targetCust && targetCust.status === 'Active') {
      await toggleCustomerStatus(id);
    } else {
      toast.info(`Customer ${id} is already inactive.`);
    }
  }, [customers, toggleCustomerStatus]);

  // =========================================================================
  // 4. PURCHASES (FARMER & MIDDLEMAN) + REAL BACKEND OTP CONFIRMATION WORKFLOW
  // =========================================================================
  const createPurchase = useCallback(
    async (payload, isDraft = false) => {
      const isFarmer = payload.supplierCategory === 'Farmer';
      const calc = calculatePurchaseTotals(payload.items || [], isFarmer ? {} : payload.charges || {});
      const primaryItem = calc.lineItems[0] || {};
      const cropSummary =
        calc.lineItems.length > 1
          ? `${primaryItem.cropName} (+${calc.lineItems.length - 1} more)`
          : primaryItem.cropName || payload.crop || '';

      const matchedSupplier = isFarmer
        ? farmers.find(
            (f) =>
              f.id === payload.supplierId ||
              f.farmerCode === payload.supplierId ||
              String(f.rawId) === String(payload.supplierRawId)
          )
        : middlemen.find(
            (m) =>
              m.id === payload.supplierId ||
              m.middlemanCode === payload.supplierId ||
              String(m.rawId) === String(payload.supplierRawId)
          );

      const supplierRawId = payload.supplierRawId || matchedSupplier?.rawId || null;

      const farmerSubtotal = calc.itemsSubtotal;
      const farmerPaid = isFarmer && String(payload.farmerPaymentStatus || '').toLowerCase() === 'paid';
      const requestTotalAmount = isFarmer ? farmerSubtotal : calc.totalPurchaseAmount;
      const requestDueAmount = isFarmer ? (farmerPaid ? 0 : farmerSubtotal) : calc.totalPurchaseAmount;
      const requestPaymentStatus = isDraft
        ? 'Draft'
        : isFarmer && farmerPaid
        ? 'Paid'
        : 'Pending';

      try {
        const created = await createVendorPurchaseApi({
          supplierCategory: isFarmer ? 'Farmer' : 'Middleman',
          supplierRawId,
          supplierId: payload.supplierId,
          billNumber:
            payload.billNumber ||
            `BILL-${dayjs().format('YYYYMMDD')}-${Math.floor(1000 + Math.random() * 9000)}`,
          cropName: primaryItem.cropName || payload.crop || '',
          cropVariety: primaryItem.cropVariety || payload.variety || 'Standard',
          quantity: calc.totalQuantity || payload.quantity || 0,
          unit: primaryItem.unit || payload.unit || 'Quintal',
          ratePerUnit: primaryItem.pricePerUnit || payload.rate || 0,
          totalAmount: requestTotalAmount,
          dueAmount: requestDueAmount,
          paymentStatus: requestPaymentStatus,
          farmerPaymentMode: isFarmer ? payload.farmerPaymentMode : null,
          additionalCharges: 0,
          chargeAllocations: null,
          purchaseDate: payload.purchaseDate || dayjs().format('YYYY-MM-DD'),
        });

        await refreshVendorPortalData(false);

        const devOtp = created?.devOtp || '';
        const otpId = created?.otpConfirmationCode || created?.otpConfirmationId || null;
        if (devOtp && otpId) {
          updateStateAndStorage(setConfirmations, STORAGE_KEYS.CONFIRMATIONS, (prev) =>
            prev.map((c) =>
              c.id === otpId ||
              String(c.rawId) === String(created?.otpConfirmationId) ||
              c.transactionId === created?.purchaseCode
                ? { ...c, demoOtpCode: devOtp, backendOtp: devOtp }
                : c
            )
          );
        }

        if (!isDraft) {
          toast.success(
            `Purchase ${created?.purchaseCode || created?.id} saved to database.`,
            {
              description: devOtp
                ? `OTP confirmation created (Dev OTP: ${devOtp}).`
                : 'OTP confirmation sent to supplier for verification.',
            }
          );
        } else {
          toast.info(`Draft purchase ${created?.purchaseCode || created?.id} saved.`);
        }

        return {
          success: true,
          purchase: {
            ...created,
            crop: cropSummary || created?.crop,
            items: calc.lineItems,
            charges: calc.chargeBreakdown,
          },
          demoOtpCode: devOtp,
          otpId,
        };
      } catch (err) {
        toast.error(err?.message || 'Failed to create purchase record.');
        return { success: false, message: err?.message || 'Failed to create purchase record.' };
      }
    },
    [farmers, middlemen, refreshVendorPortalData]
  );

  // Submit a draft purchase to trigger OTP
  const submitDraftPurchase = useCallback(
    async (purchaseId) => {
      const target = purchases.find((p) => p.id === purchaseId);
      if (!target || target.status !== 'Draft') return null;

      try {
        await updateVendorPurchaseStatusApi(
          target.rawId || target.purchaseCode || target.id,
          target.supplierCategory || 'Farmer',
          { paymentStatus: 'Pending', dueAmount: target.totalAmount }
        );
        const createdOtp = await createVendorConfirmationApi({
          transactionId: target.purchaseCode || target.id,
          partyId: target.supplierId,
          partyName: target.supplierName,
          partyCategory: target.supplierCategory,
          mobileNumber: target.mobileNumber,
          transactionType: 'Procurement Inward',
          product: target.crop,
          quantity: target.quantity,
          unit: target.unit,
          amount: target.totalAmount,
        });
        await refreshVendorPortalData(false);
        const devOtp = createdOtp?.demoOtpCode || '';
        if (devOtp && createdOtp?.id) {
          updateStateAndStorage(setConfirmations, STORAGE_KEYS.CONFIRMATIONS, (prev) =>
            prev.map((c) =>
              c.id === createdOtp.id || String(c.rawId) === String(createdOtp.rawId)
                ? { ...c, demoOtpCode: devOtp, backendOtp: devOtp }
                : c
            )
          );
        }
        toast.success(
          `Draft ${purchaseId} submitted!${devOtp ? ` Dev OTP: ${devOtp}` : ' OTP sent for verification.'}`
        );
        return { otpId: createdOtp?.id || null, demoOtpCode: devOtp };
      } catch (err) {
        toast.error(err?.message || 'Failed to submit draft purchase.');
        return null;
      }
    },
    [purchases, refreshVendorPortalData]
  );

  // =========================================================================
  // 5. OTP CONFIRMATION & VERIFICATION ENGINE (100% BACKEND VERIFIED)
  // =========================================================================
  const resendTransactionOtp = useCallback(
    async (otpIdOrTransactionId) => {
      const target = confirmations.find(
        (c) =>
          c.id === otpIdOrTransactionId ||
          String(c.rawId) === String(otpIdOrTransactionId) ||
          c.transactionId === otpIdOrTransactionId
      );
      if (!target) {
        toast.error('OTP Confirmation record not found.');
        return null;
      }
      if (target.otpStatus === 'Verified') {
        toast.info('Transaction is already verified.');
        return target;
      }

      try {
        const resent = await resendVendorConfirmationOtpApi(target.rawId || target.id);
        await refreshVendorPortalData(false);
        const newDevOtp = resent?.devOtp || resent?.demoOtpCode || '';
        if (newDevOtp) {
          updateStateAndStorage(setConfirmations, STORAGE_KEYS.CONFIRMATIONS, (prev) =>
            prev.map((c) =>
              c.id === target.id || String(c.rawId) === String(target.rawId)
                ? { ...c, demoOtpCode: newDevOtp, backendOtp: newDevOtp }
                : c
            )
          );
        }
        toast.success(
          newDevOtp ? `New OTP Sent (Dev OTP: ${newDevOtp})` : 'New OTP sent successfully.',
          { description: `Sent for ${target.transactionId} (${target.partyName}).` }
        );
        return newDevOtp || true;
      } catch (err) {
        toast.error(err?.message || 'Failed to resend OTP.');
        return null;
      }
    },
    [confirmations, refreshVendorPortalData]
  );

  const verifyTransactionOtp = useCallback(
    async (otpIdOrTransactionId, enteredCodeArg) => {
      const lookupId =
        otpIdOrTransactionId && typeof otpIdOrTransactionId === 'object'
          ? otpIdOrTransactionId.otpId || otpIdOrTransactionId.transactionId
          : otpIdOrTransactionId;
      const enteredCode =
        otpIdOrTransactionId && typeof otpIdOrTransactionId === 'object'
          ? otpIdOrTransactionId.enteredCode
          : enteredCodeArg;

      const otpRecord = confirmations.find(
        (c) =>
          c.id === lookupId ||
          String(c.rawId) === String(lookupId) ||
          c.transactionId === lookupId
      );
      if (!otpRecord) {
        toast.error('OTP record not found.');
        return { success: false, message: 'OTP record not found.' };
      }

      if (otpRecord.otpStatus === 'Verified') {
        toast.info(`Transaction ${otpRecord.transactionId} is already confirmed.`);
        return { success: true, alreadyVerified: true, message: 'Transaction is already confirmed.' };
      }

      const cleanedInput = String(enteredCode || '').trim();
      if (!cleanedInput) {
        toast.error('Please enter the 6-digit OTP.');
        return { success: false, message: 'Please enter the 6-digit OTP.' };
      }

      try {
        await verifyVendorConfirmationOtpApi(otpRecord.rawId || otpRecord.id, cleanedInput);
        await refreshVendorPortalData(false);
        toast.success(`OTP Verified! Transaction ${otpRecord.transactionId} is confirmed.`);
        return {
          success: true,
          transactionId: otpRecord.transactionId,
          message: 'Transaction verified and synced from database.',
        };
      } catch (err) {
        const msg = err?.message || 'OTP verification failed.';
        toast.error(msg);
        await refreshVendorPortalData(false);
        return { success: false, message: msg };
      }
    },
    [confirmations, refreshVendorPortalData]
  );

  // =========================================================================
  // 6. PRODUCT PROCESSING WORKFLOW (DRAFT + COMPLETION WITH TRACEABILITY)
  // =========================================================================
  const saveProcessingBatch = useCallback(
    async (payload, completeImmediately = false) => {
      const existing = payload.id
        ? processingRecords.find((r) => r.id === payload.id)
        : null;

      // Prevent duplicate completion
      if (existing && existing.status === 'Completed') {
        toast.error(`Processing batch ${existing.id} is already completed and locked.`);
        return { success: false, message: 'Batch already completed.' };
      }

      const stockBatch = inventory.find(
        (b) => b.id === payload.stockId || String(b.rawId) === String(payload.stockId)
      );
      if (!stockBatch) {
        toast.error('Please select a valid Raw Material Batch.');
        return { success: false, message: 'Invalid raw material batch.' };
      }

      const inputQty = safeNumber(payload.inputQuantity, 0);
      if (inputQty <= 0) {
        toast.error('Input quantity must be greater than zero.');
        return { success: false, message: 'Input quantity must be > 0.' };
      }

      if (inputQty > stockBatch.availableQuantity) {
        toast.error(
          `Input quantity (${inputQty} ${stockBatch.unit}) exceeds available batch stock (${stockBatch.availableQuantity} ${stockBatch.unit}).`
        );
        return {
          success: false,
          message: 'Requested input exceeds available raw material stock.',
        };
      }

      const metrics = calculateProcessingMetrics({
        inputQuantity: inputQty,
        inputUnit: payload.inputUnit || stockBatch.unit,
        batchUnitCost: stockBatch.averageCost,
        outputs: payload.outputs || [],
        expenses: payload.expenses || {},
        manualWastageQuantity: payload.wastageQuantity,
      });

      if (completeImmediately && metrics.actualOutputQuantity <= 0) {
        toast.error('Actual output quantity must be greater than zero to complete processing.');
        return { success: false, message: 'Actual output must be > 0.' };
      }

      const procId = existing ? existing.id : generateNextId('PROC-DRAFT-', processingRecords, 'id', 4);
      const procBatchNum =
        payload.batchNumber ||
        existing?.batchNumber ||
        generateBatchNumber('PRC', stockBatch.cropName, processingRecords.length + 1);

      // Draft stays local only — NEVER call createVendorProcessingBatchApi (which deducts raw stock in DB).
      if (!completeImmediately) {
        const draftRecord = {
          id: procId,
          processingDate: payload.processingDate || dayjs().format('YYYY-MM-DD'),
          rawMaterial: stockBatch.cropName,
          rawMaterialVariety: stockBatch.cropVariety,
          stockId: stockBatch.id,
          rawStockId: stockBatch.rawId,
          rawMaterialBatchNumber: stockBatch.batchNumber,
          supplierReference: `${stockBatch.supplierName} (${stockBatch.supplierId})`,
          originalPurchaseId: stockBatch.purchaseId,
          inputQuantity: metrics.totalInputQuantity,
          inputUnit: metrics.inputUnit,
          batchUnitCost: stockBatch.averageCost,
          outputs: payload.outputs || [],
          actualOutputQuantity: metrics.actualOutputQuantity,
          outputUnit: payload.outputs?.[0]?.outputUnit || metrics.inputUnit,
          wastageQuantity: metrics.wastageQuantity,
          wastagePercentage: metrics.wastagePercentage,
          expenses: metrics.expenseBreakdown,
          totalProcessingExpenses: metrics.totalProcessingExpenses,
          allocatedRawMaterialCost: metrics.allocatedRawMaterialCost,
          totalBatchCost: metrics.totalBatchCost,
          costPerUnit: metrics.costPerUnit,
          processingLocation: payload.processingLocation || '',
          batchNumber: procBatchNum,
          operatorName: payload.operatorName || '',
          notes: payload.notes || '',
          status: 'Draft',
          ledgerEntryId: null,
        };

        updateStateAndStorage(setProcessingRecords, STORAGE_KEYS.PROCESSING, (prev) => {
          const exists = prev.some((r) => r.id === procId);
          return exists
            ? prev.map((r) => (r.id === procId ? draftRecord : r))
            : [draftRecord, ...prev];
        });

        toast.info(`Processing Draft ${procId} saved locally. Raw material stock was not deducted.`);
        return { success: true, record: draftRecord };
      }

      // COMPLETE PROCESSING WORKFLOW: persist atomically to MariaDB, then sync all tables
      const apiPayload = {
        ...payload,
        stockId: stockBatch.rawId || stockBatch.id,
        rawStockId: stockBatch.rawId || stockBatch.id,
        rawMaterial: stockBatch.cropName,
        inputQuantity: metrics.totalInputQuantity,
        inputUnit: metrics.inputUnit,
        outputs: (payload.outputs || []).map((out) => ({
          ...out,
          outputQuantity: safeNumber(out.outputQuantity, 0),
          outputUnit: out.outputUnit || metrics.inputUnit,
        })),
        actualOutputQuantity: metrics.actualOutputQuantity,
        wastageQuantity: metrics.wastageQuantity,
        expenses: metrics.expenseBreakdown,
        processingDate: payload.processingDate || dayjs().format('YYYY-MM-DD'),
        processingLocation: payload.processingLocation || '',
        batchNumber: procBatchNum,
        operatorName: payload.operatorName || '',
        notes: payload.notes || '',
      };

      try {
        const created = await createVendorProcessingBatchApi(apiPayload);
        if (!created) throw new Error('Backend did not return the completed processing batch.');

        // Remove temporary local draft if we just completed it
        if (existing && existing.status === 'Draft') {
          updateStateAndStorage(setProcessingRecords, STORAGE_KEYS.PROCESSING, (prev) =>
            prev.filter((r) => r.id !== existing.id)
          );
        }

        await refreshVendorPortalData(false);

        toast.success(`Processing Batch ${created.id || procBatchNum} Completed!`, {
          description: 'Raw material stock deducted and finished product batch persisted to database.',
        });

        return { success: true, record: created };
      } catch (err) {
        const msg = err?.message || 'Failed to complete processing batch.';
        toast.error(msg);
        return { success: false, message: msg };
      }
    },
    [processingRecords, inventory, refreshVendorPortalData]
  );

  const cancelDraftProcessing = useCallback((procId) => {
    updateStateAndStorage(setProcessingRecords, STORAGE_KEYS.PROCESSING, (prev) =>
      prev.filter((r) => !(r.id === procId && r.status === 'Draft'))
    );
    toast.info(`Draft processing ${procId} cancelled.`);
  }, []);

  // =========================================================================
  // 7. FINISHED PRODUCTS MANAGEMENT & STOCK ADJUSTMENTS
  // =========================================================================
  const addFinishedProduct = useCallback(
    async (payload) => {
      try {
        const created = await createVendorFinishedProductApi(payload);
        if (!created) throw new Error('Backend did not return the created finished product.');
        await refreshVendorPortalData(false);
        toast.success(`Finished Product ${created.productName || payload.productName} created.`);
        return created;
      } catch (err) {
        toast.error(err?.message || 'Failed to create finished product.');
        throw err;
      }
    },
    [refreshVendorPortalData]
  );

  const updateFinishedProduct = useCallback(async (id, payload) => {
    const targetProd = products.find((p) => p.id === id || String(p.rawId) === String(id));
    const targetId = targetProd?.productId || targetProd?.rawId || payload?.rawId || id;
    try {
      const updated = await updateVendorFinishedProductApi(targetId, {
        ...targetProd,
        ...payload,
        rawId: targetProd?.rawId,
      });
      await refreshVendorPortalData(false);
      toast.success(`Product ${updated?.productName || id} updated.`);
      return updated;
    } catch (err) {
      toast.error(err?.message || 'Failed to update finished product.');
      throw err;
    }
  }, [products, refreshVendorPortalData]);

  const adjustFinishedProductStock = useCallback(
    async ({ productId, batchId, batchNumber, adjustmentType, quantity, reason, newSellingPrice }) => {
      const prod = products.find((p) => p.id === productId || String(p.rawId) === String(productId));
      if (!prod) return { success: false, message: 'Product not found.' };

      const delta =
        adjustmentType === 'Deduct'
          ? -Math.abs(safeNumber(quantity, 0))
          : Math.abs(safeNumber(quantity, 0));

      const nextAvail = round2(safeNumber(prod.availableQuantity, 0) + delta);
      if (nextAvail < 0) {
        toast.error('Stock adjustment prevented: finished stock cannot become negative.');
        return { success: false, message: 'Finished stock cannot become negative.' };
      }

      const sellPrice =
        newSellingPrice !== undefined && newSellingPrice !== ''
          ? safeNumber(newSellingPrice, prod.sellingPrice)
          : safeNumber(prod.sellingPrice, 0);

      const targetProdId = prod.productId || prod.rawId || productId;
      try {
        await adjustVendorFinishedProductStockApi(targetProdId, {
          batchId,
          batchNumber,
          adjustmentType,
          quantity,
          reason,
        });
        // Persist selling price update to DB as well if changed
        if (round2(sellPrice) !== round2(safeNumber(prod.sellingPrice, 0)) && sellPrice > 0) {
          await updateVendorFinishedProductApi(targetProdId, {
            ...prod,
            sellingPrice: sellPrice,
            rawId: prod.rawId,
          });
        }
        await refreshVendorPortalData(false);
        toast.success(`Stock updated for ${prod.productName} (${reason || 'Manual adjustment'}).`);
        return { success: true };
      } catch (err) {
        const msg = err?.message || 'Failed to adjust finished product stock.';
        toast.error(msg);
        return { success: false, message: msg };
      }
    },
    [products, refreshVendorPortalData]
  );

  // =========================================================================
  // 8. SELL PRODUCTS & CUSTOMER ORDERS WORKFLOW
  // =========================================================================
  const createSaleOrder = useCallback(
    async (payload, isDraft = false) => {
      const calc = calculateSalesTotals(payload.items || [], {
        discount: payload.discount,
        tax: payload.tax,
        deliveryCharges: payload.deliveryCharges,
        otherCharges: payload.otherCharges,
      });

      if (calc.lineItems.length === 0) {
        toast.error('Please add at least one finished product to sell.');
        return { success: false, message: 'No products selected.' };
      }

      // Aggregate requested qty per product to prevent overselling via duplicate line items
      const qtyByProduct = new Map();
      for (const item of calc.lineItems) {
        const prod = products.find(
          (p) => p.id === item.productId || String(p.rawId) === String(item.productId)
        );
        if (!prod) {
          toast.error(`Product ${item.productName} not found.`);
          return { success: false, message: 'Product not found.' };
        }
        if (prod.status !== 'Active') {
          toast.error(`Cannot sell inactive product: ${prod.productName}.`);
          return { success: false, message: 'Cannot sell inactive product.' };
        }
        if (prod.expiryDate && dayjs(prod.expiryDate).isBefore(dayjs(), 'day')) {
          toast.error(`Cannot sell expired product: ${prod.productName} (Expired ${prod.expiryDate}).`);
          return { success: false, message: 'Cannot sell expired product.' };
        }
        if (item.sellingQuantity <= 0) {
          toast.error(`Selling quantity for ${prod.productName} must be greater than zero.`);
          return { success: false, message: 'Quantity must be > 0.' };
        }
        const totalRequested = round2((qtyByProduct.get(prod.id) || 0) + item.sellingQuantity);
        qtyByProduct.set(prod.id, totalRequested);
        if (totalRequested > prod.availableQuantity) {
          toast.error(
            `Insufficient stock for ${prod.productName}. Available: ${prod.availableQuantity} ${prod.unit}, Requested: ${totalRequested} ${prod.unit}.`
          );
          return { success: false, message: 'Insufficient finished stock.' };
        }
      }

      const primaryItem = calc.lineItems[0];
      const productSummary =
        calc.lineItems.length > 1
          ? `${primaryItem.productName} (+${calc.lineItems.length - 1} more)`
          : primaryItem.productName;

      const salePayload = {
        customerId: payload.customerId,
        customerUserId: payload.customerUserId || payload.rawCustomerId || payload.rawId || payload.customerId,
        rawCustomerId: payload.rawCustomerId || payload.customerUserId || payload.customerId,
        customerName: payload.customerName,
        businessName: payload.businessName || '',
        mobileNumber: payload.mobileNumber || '',
        email: payload.email || '',
        deliveryAddress: payload.deliveryAddress || '',
        district: payload.district || '',
        state: payload.state || '',
        product: productSummary,
        productId: primaryItem.productId,
        batchId: primaryItem.batchId || null,
        batchNumber: primaryItem.batchNumber || 'Standard Batch',
        quantity: calc.totalQuantity,
        unit: primaryItem.unit || 'Quintal',
        unitPrice: primaryItem.pricePerUnit,
        items: calc.lineItems,
        subtotal: calc.subtotal,
        discount: calc.discount,
        tax: calc.tax,
        deliveryCharges: calc.deliveryCharges,
        otherCharges: calc.otherCharges,
        totalAmount: calc.finalAmount,
        receivedAmount: 0,
        salesDate: payload.salesDate || dayjs().format('YYYY-MM-DD'),
        expectedDeliveryDate:
          payload.expectedDeliveryDate || dayjs().add(4, 'day').format('YYYY-MM-DD'),
        expectedPaymentDate:
          payload.expectedPaymentDate || dayjs().add(15, 'day').format('YYYY-MM-DD'),
        paymentTerms: payload.paymentTerms || 'Net 15 Days',
        notes: payload.notes || '',
      };

      try {
        const created = await createVendorSaleApi(salePayload, isDraft);
        if (!created) throw new Error('Backend did not return the created sale order.');

        await refreshVendorPortalData(false);

        const saleId = created.id || created.saleCode;
        const orderId = created.orderId || created.orderCode;
        const devOtp = created.devOtp || null;

        if (!isDraft) {
          toast.success(
            `Sales Order ${orderId || saleId} Created!${devOtp ? ` Dev OTP: ${devOtp}` : ''}`,
            {
              description: 'Persisted to database. Verify customer OTP to confirm the order.',
            }
          );
        } else {
          toast.info(`Draft Sales Order ${saleId} saved to database.`);
        }

        return {
          success: true,
          sale: created,
          order: created,
          devOtp,
          demoOtpCode: devOtp,
          otpId: created.confirmationCode || created.confirmationId || null,
          confirmationId: created.confirmationId || null,
        };
      } catch (err) {
        const msg = err?.message || 'Failed to create sales order.';
        toast.error(msg);
        return { success: false, message: msg };
      }
    },
    [products, refreshVendorPortalData]
  );

  // Order Fulfilment Status Transition & Cancellation Stock Restoration
  const updateOrderStatus = useCallback(
    async (orderId, nextStatus, reason = '') => {
      const order = orders.find(
        (o) =>
          o.id === orderId ||
          String(o.rawId) === String(orderId) ||
          o.orderCode === orderId
      );
      if (!order) {
        toast.error('Order not found.');
        return { success: false, message: 'Order not found.' };
      }

      const allowedNext = VALID_ORDER_TRANSITIONS[order.orderStatus] || [];
      if (!allowedNext.includes(nextStatus)) {
        toast.error(
          `Invalid transition from "${order.orderStatus}" to "${nextStatus}". Allowed: ${allowedNext.join(', ') || 'None'}.`
        );
        return { success: false, message: 'Invalid status transition.' };
      }

      if (nextStatus === 'Confirmed' && order.otpStatus !== 'Verified') {
        toast.warning(
          `Please verify the Customer OTP (${order.otpId || 'Pending'}) before marking ${order.id} as Confirmed.`
        );
        return {
          success: false,
          requiresOtp: true,
          message: 'Customer OTP verification required before confirmation.',
        };
      }

      if (nextStatus === 'Cancelled' && !String(reason || '').trim()) {
        toast.error('A cancellation reason is required to cancel an order.');
        return { success: false, message: 'Cancellation reason required.' };
      }

      const targetId = order.rawId || order.id;
      try {
        if (nextStatus === 'Cancelled') {
          await cancelVendorOrderApi(targetId, reason);
        } else {
          await updateVendorOrderStatusApi(targetId, nextStatus, reason);
        }

        await refreshVendorPortalData(false);
        toast.success(`Order ${order.id} updated to "${nextStatus}".`);
        return { success: true };
      } catch (err) {
        const msg = err?.message || `Failed to update order ${order.id}.`;
        toast.error(msg);
        return { success: false, message: msg };
      }
    },
    [orders, refreshVendorPortalData]
  );

  // =========================================================================
  // 9. FINANCIAL SETTLEMENTS (SUPPLIER PAYMENTS & CUSTOMER RECEIPTS)
  // =========================================================================
  const recordFinancialSettlement = useCallback(
    async ({
      settlementType, // 'Supplier Payment' | 'Customer Payment'
      partyId,
      partyName,
      partyCategory, // 'Farmer' | 'Middleman' | 'Customer'
      referenceTransactionId = '',
      ledgerEntryId = '',
      amount,
      paymentMode = 'NEFT / RTGS',
      notes = '',
      date = dayjs().format('YYYY-MM-DD'),
    }) => {
      const numAmount = round2(safeNumber(amount, 0));
      if (numAmount <= 0) {
        toast.error('Payment amount must be greater than zero.');
        return { success: false, message: 'Payment amount must be greater than zero.' };
      }

      const isSupplier = settlementType === 'Supplier Payment';
      const cleanedRef = String(referenceTransactionId || '').trim();
      const isSyntheticRef = /^(PAY-S-|RCP-C-|PAY-|RCP-)/i.test(cleanedRef);
      const effectiveRef = isSyntheticRef ? '' : cleanedRef;

      // Resolve linked parent ledger entry (never settle a payment/receipt voucher itself)
      const isVoucherCat = (cat) =>
        cat === 'Supplier Payment' || cat === 'Customer Payment';

      const linkedLedger = ledger.find((l) => {
        if (isVoucherCat(l.category)) return false;
        if (ledgerEntryId && (l.id === ledgerEntryId || String(l.rawId) === String(ledgerEntryId))) {
          return true;
        }
        if (
          effectiveRef &&
          (!partyCategory || String(l.partyCategory || '').toLowerCase() === String(partyCategory).toLowerCase()) &&
          (String(l.transactionId || '').toLowerCase() === effectiveRef.toLowerCase() ||
            String(l.id || '').toLowerCase() === effectiveRef.toLowerCase())
        ) {
          return true;
        }
        return false;
      });

      const settlementPayload = {
        settlementType,
        partyId,
        partyName,
        partyCategory,
        referenceTransactionId: effectiveRef,
        ledgerEntryId: linkedLedger?.rawId || linkedLedger?.id || ledgerEntryId || '',
        amount: numAmount,
        paymentMode,
        notes,
        date,
      };

      try {
        let result = null;
        if (linkedLedger && (linkedLedger.rawId || linkedLedger.id)) {
          result = await settleVendorLedgerEntryApi(
            linkedLedger.rawId || linkedLedger.id,
            settlementPayload
          );
        } else if (isSupplier) {
          result = await payVendorSupplierApi(settlementPayload);
        } else {
          result = await recordVendorCustomerReceiptApi(settlementPayload);
        }

        await refreshVendorPortalData(false);

        toast.success(
          `${isSupplier ? 'Supplier payment' : 'Customer receipt'} of ₹${numAmount.toLocaleString('en-IN')} persisted to Ledger.`
        );
        return { success: true, result };
      } catch (err) {
        const msg = err?.message || 'Failed to record financial settlement.';
        toast.error(msg);
        return { success: false, message: msg };
      }
    },
    [ledger, refreshVendorPortalData]
  );

  // =========================================================================
  // 10. NOTIFICATIONS MANAGEMENT
  // =========================================================================
  const markNotificationRead = useCallback(
    async (id) => {
      const target = notifications.find((n) => n.id === id || String(n.rawId) === String(id));
      try {
        await markVendorNotificationReadApi(target?.rawId || id);
        updateStateAndStorage(setNotifications, STORAGE_KEYS.NOTIFICATIONS, (prev) =>
          prev.map((n) => (n.id === id || String(n.rawId) === String(id) ? { ...n, isRead: true } : n))
        );
      } catch (err) {
        toast.error(err?.message || 'Failed to mark notification as read.');
      }
    },
    [notifications]
  );

  const markAllNotificationsRead = useCallback(async () => {
    try {
      await markAllVendorNotificationsReadApi();
      updateStateAndStorage(setNotifications, STORAGE_KEYS.NOTIFICATIONS, (prev) =>
        prev.map((n) => ({ ...n, isRead: true }))
      );
      toast.success('All notifications marked as read.');
    } catch (err) {
      toast.error(err?.message || 'Failed to mark all notifications as read.');
    }
  }, []);

  const deleteNotification = useCallback(
    async (id) => {
      const target = notifications.find((n) => n.id === id || String(n.rawId) === String(id));
      try {
        await deleteVendorNotificationApi(target?.rawId || id);
        updateStateAndStorage(setNotifications, STORAGE_KEYS.NOTIFICATIONS, (prev) =>
          prev.filter((n) => n.id !== id && String(n.rawId) !== String(id))
        );
        toast.info('Notification deleted.');
      } catch (err) {
        toast.error(err?.message || 'Failed to delete notification.');
      }
    },
    [notifications]
  );

  // =========================================================================
  // 11. CONVERSION MAPPING CONFIGURATION
  // =========================================================================
  const addConversionMapping = useCallback((rawMaterial, outputConfig) => {
    updateStateAndStorage(setConversionMappings, STORAGE_KEYS.CONVERSION_MAPPINGS, (prev) => {
      const existing = prev.find((m) => m.rawMaterial === rawMaterial);
      if (existing) {
        return prev.map((m) =>
          m.rawMaterial === rawMaterial
            ? { ...m, defaultOutputs: [...m.defaultOutputs, outputConfig] }
            : m
        );
      }
      return [
        ...prev,
        {
          id: `MAP-${prev.length + 1}`,
          rawMaterial,
          defaultOutputs: [outputConfig],
        },
      ];
    });
    toast.success(`Conversion mapping updated for ${rawMaterial}.`);
  }, []);

  // =========================================================================
  // 12. RESET / SYNC FROM LIVE DATABASE
  // =========================================================================
  const resetDemoData = useCallback(async () => {
    try {
      await refreshVendorPortalData(false);
      toast.success('Vendor portal data synced from live database.');
    } catch {
      toast.error('Failed to sync from database.');
    }
  }, [refreshVendorPortalData]);

  // Global summary counters for badges & KPIs
  const unreadNotificationsCount = useMemo(
    () => notifications.filter((n) => !n.isRead).length,
    [notifications]
  );

  const pendingConfirmationsCount = useMemo(
    () =>
      confirmations.filter((c) => c.otpStatus === 'Pending' || c.otpStatus === 'Sent').length,
    [confirmations]
  );

  const financialSummary = useMemo(() => {
    const activePurchases = purchases.filter(
      (p) => p.status !== 'Draft' && p.status !== 'Cancelled'
    );
    const activeSales = sales.filter(
      (s) => s.salesStatus !== 'Draft' && s.salesStatus !== 'Cancelled'
    );
    const completedProcessing = processingRecords.filter((r) => r.status === 'Completed');
    const activeLedger = ledger.filter((l) => l.status !== 'Cancelled');

    const totalPurchasesAmount = round2(
      activePurchases.reduce((sum, p) => sum + safeNumber(p.totalAmount, 0), 0)
    );
    const totalSalesRevenue = round2(
      activeSales.reduce((sum, s) => sum + safeNumber(s.totalAmount, 0), 0)
    );
    const totalProcessingExpenses = round2(
      completedProcessing.reduce((sum, r) => sum + safeNumber(r.totalProcessingExpenses, 0), 0)
    );

    const allocatedRawMaterialCostInProcessing = round2(
      completedProcessing.reduce((sum, r) => sum + safeNumber(r.allocatedRawMaterialCost, 0), 0)
    );

    // Supplier payments & payables
    const supplierPaymentsTotal = round2(
      activeLedger
        .filter((l) => l.category === 'Supplier Payment')
        .reduce((sum, l) => sum + safeNumber(l.debit, 0), 0)
    );
    const expectedPayables = round2(
      enrichedFarmers.reduce((sum, f) => sum + safeNumber(f.pendingPayable, 0), 0) +
        enrichedMiddlemen.reduce((sum, m) => sum + safeNumber(m.pendingPayable, 0), 0)
    );

    // Customer receipts & receivables
    const customerReceiptsTotal = round2(
      activeLedger
        .filter((l) => l.category === 'Customer Payment')
        .reduce((sum, l) => sum + safeNumber(l.credit, 0), 0)
    );
    const expectedReceivables = round2(
      enrichedCustomers.reduce((sum, c) => sum + safeNumber(c.pendingReceivable, 0), 0)
    );

    // Actual COGS based on each sold line item's true productionCost / costPerUnit
    // (productionCost already includes raw material + allocated processing cost, so never double-count)
    let totalCogs = 0;
    activeSales.forEach((s) => {
      const items = Array.isArray(s.items) ? s.items : [];
      if (items.length > 0) {
        items.forEach((item) => {
          const qty = safeNumber(item.sellingQuantity ?? item.quantity, 0);
          const catalogMatch = products.find(
            (p) =>
              p.id === item.productId ||
              String(p.rawId) === String(item.productId) ||
              (p.productName && item.productName && p.productName.toLowerCase() === item.productName.toLowerCase())
          );
          const unitProdCost = safeNumber(
            item.costPerUnit ?? item.productionCost,
            safeNumber(catalogMatch?.productionCost, 0)
          );
          totalCogs = round2(totalCogs + round2(qty * unitProdCost));
        });
      } else {
        const catalogMatch = products.find((p) => p.id === s.productId);
        const qty = safeNumber(s.quantity, 0);
        const unitProdCost = safeNumber(catalogMatch?.productionCost, 0);
        totalCogs = round2(totalCogs + round2(qty * unitProdCost));
      }
    });

    const soldRawMaterialCost = totalCogs;
    const estimatedProfit = round2(totalSalesRevenue - totalCogs);

    return {
      totalPurchasesAmount,
      totalSalesRevenue,
      totalProcessingExpenses,
      allocatedRawMaterialCostInProcessing,
      soldRawMaterialCost,
      totalCogs,
      supplierPaymentsTotal,
      customerReceiptsTotal,
      expectedPayables,
      expectedReceivables,
      estimatedProfit,
    };
  }, [purchases, sales, processingRecords, ledger, products, enrichedFarmers, enrichedMiddlemen, enrichedCustomers]);

  const value = useMemo(
    () => ({
      farmers: enrichedFarmers,
      middlemen: enrichedMiddlemen,
      customers: enrichedCustomers,
      purchases,
      inventory,
      stockMovements,
      processingRecords,
      products,
      productBatches,
      sales,
      orders,
      confirmations,
      ledger,
      notifications,
      conversionMappings,
      unreadNotificationsCount,
      pendingConfirmationsCount,
      financialSummary,
      isVendorDataLoading,
      partnerDirectoryState,
      // Actions
      refreshVendorPortalData,
      refreshFarmersDirectory,
      refreshMiddlemenDirectory,
      refreshCustomersDirectory,
      fetchFarmerDetails,
      addFarmer,
      updateFarmer,
      toggleFarmerStatus,
      deleteFarmer,
      fetchMiddlemanDetails,
      addMiddleman,
      updateMiddleman,
      toggleMiddlemanStatus,
      deleteMiddleman,
      fetchCustomerDetails,
      addCustomer,
      updateCustomer,
      toggleCustomerStatus,
      deleteCustomer,
      createPurchase,
      submitDraftPurchase,
      resendTransactionOtp,
      verifyTransactionOtp,
      saveProcessingBatch,
      cancelDraftProcessing,
      addFinishedProduct,
      updateFinishedProduct,
      adjustFinishedProductStock,
      createSaleOrder,
      updateOrderStatus,
      recordFinancialSettlement,
      markNotificationRead,
      markAllNotificationsRead,
      deleteNotification,
      addConversionMapping,
      pushNotification,
      resetDemoData,
    }),
    [
      enrichedFarmers,
      enrichedMiddlemen,
      enrichedCustomers,
      purchases,
      inventory,
      stockMovements,
      processingRecords,
      products,
      productBatches,
      sales,
      orders,
      confirmations,
      ledger,
      notifications,
      conversionMappings,
      unreadNotificationsCount,
      pendingConfirmationsCount,
      financialSummary,
      isVendorDataLoading,
      partnerDirectoryState,
      refreshVendorPortalData,
      refreshFarmersDirectory,
      refreshMiddlemenDirectory,
      refreshCustomersDirectory,
      fetchFarmerDetails,
      addFarmer,
      updateFarmer,
      toggleFarmerStatus,
      deleteFarmer,
      fetchMiddlemanDetails,
      addMiddleman,
      updateMiddleman,
      toggleMiddlemanStatus,
      deleteMiddleman,
      fetchCustomerDetails,
      addCustomer,
      updateCustomer,
      toggleCustomerStatus,
      deleteCustomer,
      createPurchase,
      submitDraftPurchase,
      resendTransactionOtp,
      verifyTransactionOtp,
      saveProcessingBatch,
      cancelDraftProcessing,
      addFinishedProduct,
      updateFinishedProduct,
      adjustFinishedProductStock,
      createSaleOrder,
      updateOrderStatus,
      recordFinancialSettlement,
      markNotificationRead,
      markAllNotificationsRead,
      deleteNotification,
      addConversionMapping,
      pushNotification,
      resetDemoData,
    ]
  );

  return <VendorContext.Provider value={value}>{children}</VendorContext.Provider>;
}

export default VendorProvider;

