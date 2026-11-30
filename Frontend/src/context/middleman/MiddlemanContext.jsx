import React, { useState, useEffect, useMemo, useCallback } from 'react';
import { MiddlemanContext } from './context';
import { INITIAL_PROFILE } from '../../data/mock/middleman/profileData';
import { INITIAL_FARMERS } from '../../data/mock/middleman/farmerData';
import { INITIAL_VENDORS } from '../../data/mock/middleman/vendorData';
import { INITIAL_CUSTOMERS } from '../../data/mock/middleman/customerData';
import { INITIAL_PURCHASES } from '../../data/mock/middleman/purchaseData';
import { INITIAL_INVENTORY_BATCHES } from '../../data/mock/middleman/inventoryData';
import { INITIAL_VENDOR_SALES, INITIAL_CUSTOMER_SALES } from '../../data/mock/middleman/salesData';
import { INITIAL_CONFIRMATIONS } from '../../data/mock/middleman/confirmationData';
import { INITIAL_LEDGER_ENTRIES } from '../../data/mock/middleman/ledgerData';
import { INITIAL_NOTIFICATIONS } from '../../data/mock/middleman/notificationData';
import { generateId } from '../../utils/middleman/transactionHelpers';
import { allocateInventoryFIFO, calculateGrossProfit, calculateOutstandingPosition } from '../../utils/middleman/calculations';
import { calculatePaymentStatus } from '../../utils/middleman/paymentStatusHelpers';
import { useAuth } from '../../hooks/useAuth';
import {
  fetchMiddlemanProfile,
  fetchMiddlemanProfileById,
  updateMiddlemanProfile,
  mapMiddlemanDtoToProfile,
} from '../../services/profileService';
import {
  fetchMiddlemanFarmersApi,
  registerMiddlemanFarmerApi,
  updateMiddlemanFarmerApi,
} from '../../services/middlemanFarmerService';
import {
  fetchMiddlemanPurchasesApi,
  createMiddlemanPurchaseApi,
} from '../../services/middlemanPurchaseService';
import {
  fetchMiddlemanDashboardApi,
  fetchMiddlemanInventoryApi,
  createMiddlemanInventoryBatchApi,
  updateMiddlemanInventoryBatchApi,
  fetchMiddlemanLedgerApi,
  createMiddlemanLedgerApi,
  updateMiddlemanLedgerApi,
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
  fetchMiddlemanVendorSalesApi,
  createMiddlemanVendorSaleApi,
} from '../../services/middlemanVendorService';
import {
  fetchMiddlemanConfirmationsApi,
  verifyMiddlemanOtpApi,
  rejectMiddlemanOtpApi,
  resendMiddlemanOtpApi,
} from '../../services/middlemanConfirmationsService';
import {
  fetchMiddlemanCustomersApi,
  registerMiddlemanCustomerApi,
  updateMiddlemanCustomerApi,
  fetchMiddlemanCustomerSalesApi,
  createMiddlemanCustomerSaleApi,
} from '../../services/middlemanCustomerService';

const STORAGE_KEY = 'agriconnect_middleman_state_v1';

export const MiddlemanProvider = ({ children }) => {
  const { user, token, updateUserMobile } = useAuth();
  const authKey = String(user?.userId || user?.fullName || '');

  // Load state from localStorage or initialize from mock data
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
  if (authKey && authKey !== trackedAuthKey) {
    setTrackedAuthKey(authKey);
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

  const [farmers, setFarmers] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_farmers`);
      return saved ? JSON.parse(saved) : INITIAL_FARMERS;
    } catch {
      return INITIAL_FARMERS;
    }
  });

  const [vendors, setVendors] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_vendors`);
      return saved ? JSON.parse(saved) : INITIAL_VENDORS;
    } catch {
      return INITIAL_VENDORS;
    }
  });

  const [customers, setCustomers] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_customers`);
      return saved ? JSON.parse(saved) : INITIAL_CUSTOMERS;
    } catch {
      return INITIAL_CUSTOMERS;
    }
  });

  const [purchases, setPurchases] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_purchases`);
      return saved ? JSON.parse(saved) : INITIAL_PURCHASES;
    } catch {
      return INITIAL_PURCHASES;
    }
  });

  const [inventory, setInventory] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_inventory`);
      return saved ? JSON.parse(saved) : INITIAL_INVENTORY_BATCHES;
    } catch {
      return INITIAL_INVENTORY_BATCHES;
    }
  });

  const [vendorSales, setVendorSales] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_vendor_sales`);
      return saved ? JSON.parse(saved) : INITIAL_VENDOR_SALES;
    } catch {
      return INITIAL_VENDOR_SALES;
    }
  });

  const [customerSales, setCustomerSales] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_customer_sales`);
      return saved ? JSON.parse(saved) : INITIAL_CUSTOMER_SALES;
    } catch {
      return INITIAL_CUSTOMER_SALES;
    }
  });

  const [confirmations, setConfirmations] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_confirmations`);
      return saved ? JSON.parse(saved) : INITIAL_CONFIRMATIONS;
    } catch {
      return INITIAL_CONFIRMATIONS;
    }
  });

  const [ledger, setLedger] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_ledger`);
      return saved ? JSON.parse(saved) : INITIAL_LEDGER_ENTRIES;
    } catch {
      return INITIAL_LEDGER_ENTRIES;
    }
  });

  const [notifications, setNotifications] = useState(() => {
    try {
      const saved = localStorage.getItem(`${STORAGE_KEY}_notifications`);
      return saved ? JSON.parse(saved) : INITIAL_NOTIFICATIONS;
    } catch {
      return INITIAL_NOTIFICATIONS;
    }
  });

  const [dashboardData, setDashboardData] = useState(null);

  // Sync to localStorage
  useEffect(() => {
    try {
      localStorage.setItem(`${STORAGE_KEY}_profile`, JSON.stringify(profile));
      localStorage.setItem(`${STORAGE_KEY}_farmers`, JSON.stringify(farmers));
      localStorage.setItem(`${STORAGE_KEY}_vendors`, JSON.stringify(vendors));
      localStorage.setItem(`${STORAGE_KEY}_customers`, JSON.stringify(customers));
      localStorage.setItem(`${STORAGE_KEY}_purchases`, JSON.stringify(purchases));
      localStorage.setItem(`${STORAGE_KEY}_inventory`, JSON.stringify(inventory));
      localStorage.setItem(`${STORAGE_KEY}_vendor_sales`, JSON.stringify(vendorSales));
      localStorage.setItem(`${STORAGE_KEY}_customer_sales`, JSON.stringify(customerSales));
      localStorage.setItem(`${STORAGE_KEY}_confirmations`, JSON.stringify(confirmations));
      localStorage.setItem(`${STORAGE_KEY}_ledger`, JSON.stringify(ledger));
      localStorage.setItem(`${STORAGE_KEY}_notifications`, JSON.stringify(notifications));
    } catch {
      // ignore quota errors
    }
  }, [profile, farmers, vendors, customers, purchases, inventory, vendorSales, customerSales, confirmations, ledger, notifications]);

  // Notifications helper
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
    setNotifications((prev) => prev.map((n) => (n.id === id ? { ...n, isRead: true } : n)));
    markMiddlemanNotificationReadApi(id).catch(() => { });
  }, []);

  const markAllNotificationsAsRead = useCallback(() => {
    setNotifications((prev) => prev.map((n) => ({ ...n, isRead: true })));
    markAllMiddlemanNotificationsReadApi().catch(() => { });
  }, []);

  const deleteNotification = useCallback((id) => {
    setNotifications((prev) => prev.filter((n) => n.id !== id));
    deleteMiddlemanNotificationApi(id).catch(() => { });
  }, []);

  // Fetch Middleman profile from backend API (GET /api/v1/middleman-profile and GET /api/v1/middleman-profile/{id})
  const refreshProfile = useCallback(async (explicitId = null) => {
    try {
      const dto = explicitId
        ? await fetchMiddlemanProfileById(explicitId)
        : await fetchMiddlemanProfile();
      if (dto && typeof dto === 'object') {
        const detailedDto =
          !explicitId && dto.id
            ? await fetchMiddlemanProfileById(dto.id).catch(() => dto)
            : dto;
        setProfile((prev) => mapMiddlemanDtoToProfile(detailedDto || dto, prev));
        if ((detailedDto || dto).mobile) {
          updateUserMobile((detailedDto || dto).mobile);
        }
        return detailedDto || dto;
      }
      return null;
    } catch {
      return null;
    }
  }, [updateUserMobile]);

  // Fetch Middleman Farmers from backend API (GET /api/v1/middleman/farmers)
  const refreshFarmers = useCallback(async () => {
    try {
      const apiFarmers = await fetchMiddlemanFarmersApi();
      if (apiFarmers && Array.isArray(apiFarmers) && apiFarmers.length > 0) {
        setFarmers(apiFarmers);
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  // Fetch Middleman Purchases from backend API (GET /api/v1/middleman/purchases)
  const refreshPurchases = useCallback(async () => {
    try {
      const apiPurchases = await fetchMiddlemanPurchasesApi();
      if (apiPurchases && Array.isArray(apiPurchases) && apiPurchases.length > 0) {
        setPurchases(apiPurchases);
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  // Fetch unified Middleman Dashboard from backend API (GET /api/v1/middleman/dashboard)
  const refreshDashboard = useCallback(async () => {
    try {
      const data = await fetchMiddlemanDashboardApi();
      if (data && typeof data === 'object') {
        setDashboardData(data);
      }
      return data;
    } catch {
      return null;
    }
  }, []);

  // Fetch Middleman Inventory from backend API (GET /api/v1/middleman/inventory)
  const refreshInventory = useCallback(async () => {
    try {
      const apiBatches = await fetchMiddlemanInventoryApi();
      if (apiBatches && Array.isArray(apiBatches) && apiBatches.length > 0) {
        setInventory(apiBatches);
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  // Fetch Middleman Ledger from backend API (GET /api/v1/middleman/ledger)
  const refreshLedger = useCallback(async () => {
    try {
      const apiLedger = await fetchMiddlemanLedgerApi();
      if (apiLedger && Array.isArray(apiLedger) && apiLedger.length > 0) {
        setLedger(apiLedger);
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  // Fetch Middleman Notifications from backend API (GET /api/v1/middleman/notifications)
  const refreshNotifications = useCallback(async () => {
    try {
      const apiNotifs = await fetchMiddlemanNotificationsApi({ status: 'All', timeRange: 'All' });
      if (apiNotifs && Array.isArray(apiNotifs) && apiNotifs.length > 0) {
        setNotifications(apiNotifs);
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  // Fetch Middleman Vendors from backend API (GET /api/v1/middleman/vendors)
  const refreshVendors = useCallback(async () => {
    try {
      const apiVendors = await fetchMiddlemanVendorsApi();
      if (apiVendors && Array.isArray(apiVendors) && apiVendors.length > 0) {
        setVendors(apiVendors);
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  // Fetch Middleman Vendor Sales from backend API (GET /api/v1/middleman/vendor-sales)
  const refreshVendorSales = useCallback(async () => {
    try {
      const apiSales = await fetchMiddlemanVendorSalesApi();
      if (apiSales && Array.isArray(apiSales) && apiSales.length > 0) {
        setVendorSales(apiSales);
        setVendors((prev) => {
          const existingIds = new Set(prev.map((v) => v.vendorId || v.businessName));
          const newVendors = [];
          apiSales.forEach((s) => {
            const vKey = s.vendorId || s.businessName;
            if (vKey && !existingIds.has(vKey)) {
              existingIds.add(vKey);
              newVendors.push({
                vendorId: s.vendorId || `VEN-${String(s.id || 1).padStart(4, '0')}`,
                businessName: s.businessName || s.vendorName || 'Agro Vendor',
                ownerName: s.ownerName || '',
                mobile: s.mobile || '',
                businessType: 'Grain Wholesaler / Trader',
                district: s.district || 'Guntur',
                state: 'Andhra Pradesh',
                gstNumber: s.gstNumber || '',
                totalPurchases: 1,
                totalPurchaseValue: s.totalAmount || 0,
                outstandingReceivables: s.totalAmount || 0,
                status: 'Active',
              });
            }
          });
          return newVendors.length > 0 ? [...prev, ...newVendors] : prev;
        });
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  // Fetch Middleman Customers from backend API (GET /api/v1/middleman/customers)
  const refreshCustomers = useCallback(async () => {
    try {
      const apiCusts = await fetchMiddlemanCustomersApi();
      if (apiCusts && Array.isArray(apiCusts) && apiCusts.length > 0) {
        setCustomers(apiCusts);
      }
    } catch {
      // fallback smoothly
    }
  }, []);

  // Fetch Middleman Customer Sales from backend API (GET /api/v1/middleman/customer-sales)
  const refreshCustomerSales = useCallback(async () => {
    try {
      const apiCustSales = await fetchMiddlemanCustomerSalesApi();
      if (apiCustSales && Array.isArray(apiCustSales) && apiCustSales.length > 0) {
        setCustomerSales(apiCustSales);
      }
    } catch {
      // fallback smoothly
    }
  }, []);

  // Fetch Middleman Confirmations from backend API (GET /api/v1/middleman/confirmations)
  const refreshConfirmations = useCallback(async () => {
    try {
      const apiConfirmations = await fetchMiddlemanConfirmationsApi();
      if (apiConfirmations && Array.isArray(apiConfirmations) && apiConfirmations.length > 0) {
        setConfirmations(apiConfirmations);
      }
    } catch {
      // fallback smoothly to existing state
    }
  }, []);

  useEffect(() => {
    Promise.resolve().then(() => {
      refreshDashboard();
      refreshProfile();
      refreshFarmers();
      refreshPurchases();
      refreshVendors();
      refreshInventory();
      refreshLedger();
      refreshNotifications();
      refreshVendorSales();
      refreshConfirmations();
      refreshCustomers();
      refreshCustomerSales();
    });
  }, [
    token,
    user?.role,
    authKey,
    refreshDashboard,
    refreshProfile,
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

  // Profile actions (PUT /api/v1/middleman-profile/{id})
  const updateProfile = useCallback(async (data) => {
    const currentId = data?.id ?? profile?.id;
    setProfile((prev) => ({ ...prev, ...data }));

    if (data?.mobile) {
      updateUserMobile(data.mobile);
    }

    try {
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
      }
    } catch (err) {
      console.warn('Updating profile API issue:', err);
    }

    addNotification({
      title: 'Business Profile Updated',
      description: 'Your Middleman business details were saved successfully.',
      category: 'Transaction Completed',
      actionUrl: '/middleman/profile',
    });
  }, [addNotification, profile, updateUserMobile]);

  // Farmer actions
  const addFarmer = useCallback(async (data) => {
    const tempId = generateId('FAR');
    const newFarmer = {
      farmerId: tempId,
      totalPurchases: 0,
      totalQuantityPurchased: 0,
      totalPurchaseValue: 0,
      outstandingPayables: 0,
      pendingConfirmations: 0,
      status: 'Active',
      ...data,
    };
    setFarmers((prev) => [newFarmer, ...prev]);

    let savedFarmer = newFarmer;
    try {
      const saved = await registerMiddlemanFarmerApi(data);
      if (saved && (saved.farmerId || saved.id)) {
        savedFarmer = { ...newFarmer, ...saved };
        setFarmers((prev) =>
          prev.map((f) => (f.farmerId === tempId ? savedFarmer : f))
        );
      }
    } catch (err) {
      console.warn('Syncing farmer to backend API had non-blocking issue:', err);
    }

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
    setFarmers((prev) => prev.map((f) => (f.farmerId === id ? { ...f, ...data } : f)));
    try {
      const saved = await updateMiddlemanFarmerApi(id, data);
      if (saved && (saved.farmerId || saved.id)) {
        setFarmers((prev) =>
          prev.map((f) => (f.farmerId === id ? { ...f, ...saved } : f))
        );
      }
    } catch (err) {
      console.warn('Updating farmer in backend API had non-blocking issue:', err);
    }
  }, []);

  // Vendor actions
  const addVendor = useCallback(async (data) => {
    const tempId = generateId('VEN');
    let newVendor = {
      vendorId: tempId,
      totalPurchases: 0,
      totalPurchaseValue: 0,
      outstandingReceivables: 0,
      status: 'Active',
      ...data,
    };
    setVendors((prev) => [newVendor, ...prev]);

    try {
      const saved = await registerMiddlemanVendorApi(data);
      if (saved && (saved.vendorId || saved.id)) {
        newVendor = { ...newVendor, ...saved };
        setVendors((prev) =>
          prev.map((v) => (v.vendorId === tempId ? newVendor : v))
        );
      }
    } catch (err) {
      console.warn('Syncing vendor to backend API had non-blocking issue:', err);
    }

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
    setVendors((prev) => prev.map((v) => (v.vendorId === id ? { ...v, ...data } : v)));
    try {
      const saved = await updateMiddlemanVendorApi(id, data);
      if (saved && (saved.vendorId || saved.id)) {
        setVendors((prev) =>
          prev.map((v) => (v.vendorId === id ? { ...v, ...saved } : v))
        );
      }
    } catch (err) {
      console.warn('Updating vendor in backend API had non-blocking issue:', err);
    }
  }, []);

  // Customer actions
  const addCustomer = useCallback(async (data) => {
    const tempId = generateId('CUS');
    let newCustomer = {
      customerId: tempId,
      totalPurchases: 0,
      totalPurchaseValue: 0,
      outstandingReceivables: 0,
      status: 'Active',
      ...data,
    };
    setCustomers((prev) => [newCustomer, ...prev]);

    try {
      const saved = await registerMiddlemanCustomerApi(data);
      if (saved && (saved.customerId || saved.id)) {
        newCustomer = { ...newCustomer, ...saved };
        setCustomers((prev) => prev.map((c) => (c.customerId === tempId ? newCustomer : c)));
      }
    } catch (err) {
      console.warn('registerMiddlemanCustomerApi fallback:', err?.message || err);
    }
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
    setCustomers((prev) => prev.map((c) => (c.customerId === id ? { ...c, ...data } : c)));
    try {
      await updateMiddlemanCustomerApi(id, data);
    } catch (err) {
      console.warn('updateMiddlemanCustomerApi fallback:', err?.message || err);
    }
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
      console.warn('Syncing purchase to backend API had non-blocking issue:', err);
    }

    // Persist stock batch directly to Middleman Inventory in backend DB
    if (!isDraft && data.cropName && Number(data.quantity) > 0) {
      const stockId = generateId('STK');
      const batchPayload = {
        stockId,
        purchaseId: purchaseRecord.purchaseId || tempId,
        farmerId: data.farmerId || null,
        farmerName: data.farmerName || '',
        cropName: data.cropName,
        variety: data.variety || 'Standard',
        unit: data.unit || 'Quintal',
        purchaseDate: data.purchaseDate || new Date().toISOString().slice(0, 10),
        purchasedQuantity: Number(data.quantity),
        availableQuantity: Number(data.quantity),
        soldQuantity: 0,
        purchaseRate: Number(data.rate || 0),
        allocatedCharges: Number(data.additionalCharges || 0),
        averageCost: Number(data.averageCostPerUnit || data.rate || 0),
        quality: data.quality || 'Grade A',
        godownLocation: data.pickupLocation || 'Main AMC Warehouse',
        minimumThreshold: 10,
        status: 'In Stock',
      };
      setInventory((prev) => [batchPayload, ...prev]);
      createMiddlemanInventoryBatchApi(batchPayload)
        .then((savedBatch) => {
          if (savedBatch && (savedBatch.stockId || savedBatch.id)) {
            setInventory((prev) =>
              prev.map((b) => (b.stockId === stockId ? { ...b, ...savedBatch } : b))
            );
          }
        })
        .catch((err) => console.warn('Saving inventory batch on purchase issue:', err));
    }

    if (!isDraft) {
      // Create pending confirmation record
      const confId = generateId('CONF-F');
      const confirmationItem = {
        confirmationId: confId,
        transactionId: purchaseRecord.purchaseId,
        transactionType: 'Farmer Purchase',
        partyType: 'Farmer',
        partyId: data.farmerId,
        partyName: data.farmerName,
        partyMobile: data.farmerMobile,
        crop: data.cropName,
        variety: data.variety || 'Standard',
        quantity: data.quantity,
        unit: data.unit || 'Quintal',
        pricePerUnit: data.rate,
        additionalCharges: data.additionalCharges || 0,
        transactionAmount: data.totalAmount,
        otpStatus: 'Pending',
        requestDate: new Date().toISOString().replace('T', ' ').slice(0, 16),
        expiryDate: new Date(Date.now() + 48 * 3600 * 1000).toISOString().replace('T', ' ').slice(0, 16),
        confirmationDate: null,
        expectedPaymentDate: data.expectedPaymentDate,
        notes: data.notes || '',
      };
      setConfirmations((prev) => [confirmationItem, ...prev]);

      // Add corresponding ledger entry for non-draft purchase with 'Unpaid' status
      const purchaseLedgerItem = {
        ledgerId: generateId('LED'),
        date: data.purchaseDate || new Date().toISOString().slice(0, 10),
        transactionId: purchaseRecord.purchaseId || tempId,
        category: 'Farmer Purchase',
        description: `Procurement: ${data.quantity} ${data.unit || 'Quintal'} of ${data.cropName} from ${data.farmerName || 'Farmer'}`,
        partyId: data.farmerId || 'FAR-0001',
        partyName: data.farmerName || 'Farmer',
        partyCategory: 'Farmer',
        debit: 0,
        credit: Number(data.totalAmount) || 0,
        processingExpenses: Number(data.additionalCharges) || 0,
        settledAmount: 0,
        outstandingAmount: Number(data.totalAmount) || 0,
        expectedPaymentDate: data.expectedPaymentDate || null,
        status: 'Unpaid',
      };
      setLedger((prev) => {
        if (prev.some((l) => l.transactionId === purchaseLedgerItem.transactionId)) return prev;
        return [purchaseLedgerItem, ...prev];
      });

      if (typeof refreshLedger === 'function') {
        refreshLedger().catch(() => {});
      }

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
  }, [addNotification, refreshLedger]);

  // Vendor Sale Actions
  const createVendorSale = useCallback(async (data, isDraft = false) => {
    const saleId = generateId('SAL');
    const newSale = {
      saleId,
      ...data,
      otpStatus: isDraft ? 'Draft' : 'Pending',
      status: isDraft ? 'Draft' : 'Pending Confirmation',
      confirmationDate: null,
      cogs: 0,
    };

    setVendorSales((prev) => [newSale, ...prev]);

    try {
      const saved = await createMiddlemanVendorSaleApi({ ...data, isDraft });
      if (saved && (saved.saleId || saved.saleCode || saved.id)) {
        setVendorSales((prev) =>
          prev.map((s) => (s.saleId === saleId ? { ...s, ...saved } : s))
        );
      }
    } catch (err) {
      console.warn('Syncing vendor sale to backend API had non-blocking issue:', err);
    }

    // Persist Vendor Sale transaction in the financial ledger
    const ledgerPayload = {
      date: data.salesDate || new Date().toISOString().slice(0, 10),
      transactionId: saleId,
      category: 'Vendor Sale',
      description: `Sale of ${data.quantity} ${data.unit || 'Quintal'} ${data.cropName} to ${data.businessName}`,
      partyId: data.vendorId || 'VEN-0001',
      partyName: data.businessName,
      partyCategory: 'Vendor',
      debit: Number(data.totalAmount) || 0,
      credit: 0,
      processingExpenses: 0,
      settledAmount: 0,
      outstandingAmount: Number(data.totalAmount) || 0,
      expectedPaymentDate: data.expectedPaymentDate || null,
      status: isDraft ? 'Draft' : 'Unpaid',
    };
    createMiddlemanLedgerApi(ledgerPayload)
      .then((savedLedger) => {
        if (savedLedger) {
          setLedger((prev) => [savedLedger, ...prev]);
        }
      })
      .catch((err) => console.warn('Saving vendor sale to ledger issue:', err))
      .finally(() => {
        if (typeof refreshLedger === 'function') {
          refreshLedger().catch(() => {});
        }
      });

    if (!isDraft) {
      const confId = generateId('CONF-V');
      const confirmationItem = {
        confirmationId: confId,
        transactionId: saleId,
        transactionType: 'Vendor Sale',
        partyType: 'Vendor',
        partyId: data.vendorId,
        partyName: data.businessName,
        partyMobile: data.mobile,
        crop: data.cropName,
        variety: data.variety || 'Standard',
        quantity: data.quantity,
        unit: data.unit || 'Quintal',
        pricePerUnit: data.rate,
        additionalCharges: data.additionalCharges || 0,
        transactionAmount: data.totalAmount,
        otpStatus: 'Pending',
        requestDate: new Date().toISOString().replace('T', ' ').slice(0, 16),
        expiryDate: new Date(Date.now() + 48 * 3600 * 1000).toISOString().replace('T', ' ').slice(0, 16),
        confirmationDate: null,
        expectedPaymentDate: data.expectedPaymentDate,
        notes: data.notes || '',
      };
      setConfirmations((prev) => [confirmationItem, ...prev]);

      addNotification({
        title: 'Vendor Sale OTP Sent',
        description: `Pending OTP confirmation from ${data.businessName} for ${data.quantity} ${data.unit || 'Quintal'} ${data.cropName}.`,
        category: 'Vendor Purchase Confirmation',
        relatedId: saleId,
        partyName: data.businessName,
        actionUrl: '/middleman/confirmations',
      });
    }

    return newSale;
  }, [addNotification, refreshLedger]);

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
          if (saved && (saved.saleId || saved.id)) {
            saleRecord = { ...saleRecord, ...saved };
            setCustomerSales((prev) => prev.map((s) => (s.saleId === tempSaleId ? saleRecord : s)));
          }
        } catch (err) {
          console.warn('createMiddlemanCustomerSaleApi fallback:', err?.message || err);
        }

        const resolvedSaleId = saleRecord.saleId || tempSaleId;

        if (!isDraft) {
          // Persist Customer Sale transaction in the financial ledger
          const custLedgerPayload = {
            date: data.salesDate || new Date().toISOString().slice(0, 10),
            transactionId: resolvedSaleId,
            category: 'Customer Sale',
            description: `Sale of ${data.quantity} ${data.unit || 'Quintal'} ${data.cropName} to ${data.customerName || 'Customer'}`,
            partyId: data.customerId || 'CUS-0001',
            partyName: data.customerName || 'Customer',
            partyCategory: 'Customer',
            debit: Number(data.finalAmount ?? data.totalAmount) || 0,
            credit: 0,
            processingExpenses: Number(data.deliveryCharges) || 0,
            settledAmount: 0,
            outstandingAmount: Number(data.finalAmount ?? data.totalAmount) || 0,
            expectedPaymentDate: data.expectedPaymentDate || null,
            status: 'Unpaid',
          };
          setLedger((prev) => {
            if (prev.some((l) => l.transactionId === resolvedSaleId)) return prev;
            return [custLedgerPayload, ...prev];
          });
          createMiddlemanLedgerApi(custLedgerPayload)
            .then((savedLedger) => {
              if (savedLedger) {
                setLedger((prev) => [savedLedger, ...prev.filter((l) => l.transactionId !== resolvedSaleId)]);
              }
            })
            .catch((err) => console.warn('Saving customer sale to ledger issue:', err))
            .finally(() => {
              if (typeof refreshLedger === 'function') {
                refreshLedger().catch(() => {});
              }
            });

          const confId = generateId('CONF-C');
          const confirmationItem = {
            confirmationId: confId,
            transactionId: resolvedSaleId,
            transactionType: 'Customer Sale',
            partyType: 'Customer',
            partyId: data.customerId,
            partyName: data.customerName,
            partyMobile: data.mobile,
            crop: data.cropName,
            variety: data.variety || 'Standard',
            quantity: data.quantity,
            unit: data.unit || 'Quintal',
            pricePerUnit: data.price,
            additionalCharges: data.deliveryCharges || 0,
            transactionAmount: data.finalAmount,
            otpStatus: 'Pending',
            requestDate: new Date().toISOString().replace('T', ' ').slice(0, 16),
            expiryDate: new Date(Date.now() + 48 * 3600 * 1000).toISOString().replace('T', ' ').slice(0, 16),
            confirmationDate: null,
            expectedPaymentDate: data.expectedPaymentDate,
            notes: data.notes || '',
          };
          setConfirmations((prev) => [confirmationItem, ...prev]);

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
      }, [addNotification, refreshLedger]);

      // Centralized OTP Confirmation Action (Simulated Verified Interaction)
      const confirmTransaction = useCallback((confirmationId, otpCode) => {
        const confItem = confirmations.find((c) => c.confirmationId === confirmationId || c.id === confirmationId);
        if (!confItem || confItem.otpStatus === 'Confirmed') return;

        const targetId = confItem.confirmationId || confItem.id || confirmationId;
        const codeToVerify = otpCode || confItem.demoOtpCode || '488031';
        verifyMiddlemanOtpApi(targetId, codeToVerify).catch(() => null);

        const now = new Date().toISOString().replace('T', ' ').slice(0, 16);

        // 1. Update confirmation status
        setConfirmations((prev) =>
          prev.map((c) =>
            (c.confirmationId === confItem.confirmationId || (confItem.id && c.id === confItem.id))
              ? { ...c, otpStatus: 'Confirmed', confirmationDate: now }
              : c
          )
        );

        // 2. Handle Farmer Purchase Confirmation -> Adds stock to Inventory & records in Ledger
        if (confItem.transactionType === 'Farmer Purchase') {
          const purchase = purchases.find((p) => p.purchaseId === confItem.transactionId);
          if (purchase) {
            // Update purchase record
            setPurchases((prev) =>
              prev.map((p) =>
                p.purchaseId === purchase.purchaseId
                  ? { ...p, otpStatus: 'Confirmed', status: 'Completed', confirmationDate: now }
                  : p
              )
            );

            // Create new Inventory Batch if not already created during purchase
            const existingBatch = inventory.find((b) => b.purchaseId === purchase.purchaseId);
            let resolvedStockId = existingBatch?.stockId || '';
            if (!existingBatch) {
              const stockId = generateId('STK');
              resolvedStockId = stockId;
              const newBatch = {
                stockId,
                purchaseId: purchase.purchaseId,
                farmerId: purchase.farmerId,
                farmerName: purchase.farmerName,
                cropName: purchase.cropName,
                variety: purchase.variety || 'Standard',
                unit: purchase.unit || 'Quintal',
                purchaseDate: purchase.purchaseDate || now.slice(0, 10),
                purchasedQuantity: Number(purchase.quantity),
                soldQuantity: 0,
                availableQuantity: Number(purchase.quantity),
                purchaseRate: Number(purchase.rate),
                allocatedCharges: Number(purchase.additionalCharges || 0),
                averageCost: Number(purchase.averageCostPerUnit || purchase.rate),
                quality: purchase.quality || 'Grade A',
                status: 'In Stock',
                godownLocation: purchase.pickupLocation || 'Main AMC Warehouse',
              };
              setInventory((prev) => [newBatch, ...prev]);
              createMiddlemanInventoryBatchApi(newBatch)
                .then((savedBatch) => {
                  if (savedBatch && (savedBatch.stockId || savedBatch.id)) {
                    setInventory((prev) =>
                      prev.map((b) => (b.stockId === stockId ? { ...b, ...savedBatch } : b))
                    );
                  }
                })
                .catch(() => { });
            }

            // Update Farmer stats
            setFarmers((prev) =>
              prev.map((f) =>
                f.farmerId === purchase.farmerId
                  ? {
                    ...f,
                    totalPurchases: (f.totalPurchases || 0) + 1,
                    totalQuantityPurchased: (f.totalQuantityPurchased || 0) + Number(purchase.quantity),
                    totalPurchaseValue: (f.totalPurchaseValue || 0) + Number(purchase.totalAmount),
                    outstandingPayables: (f.outstandingPayables || 0) + Number(purchase.totalAmount),
                  }
                  : f
              )
            );

            // Add or update Ledger entry (Payable to Farmer)
            setLedger((prev) => {
              const exists = prev.find((l) => l.transactionId === purchase.purchaseId);
              if (exists) {
                const total = exists.credit > 0 ? exists.credit : Number(purchase.totalAmount);
                const settled = Number(exists.settledAmount) || 0;
                const outstanding = exists.outstandingAmount !== undefined ? Number(exists.outstandingAmount) : Math.max(0, total - settled);
                const status = calculatePaymentStatus(total, settled, outstanding, exists.status);
                return prev.map((l) =>
                  l.transactionId === purchase.purchaseId
                    ? { ...l, status }
                    : l
                );
              }
              const newLedger = {
                ledgerId: generateId('LED'),
                date: purchase.purchaseDate || now.slice(0, 10),
                transactionId: purchase.purchaseId,
                description: `Purchase of ${purchase.quantity} ${purchase.unit || 'Qtl'} ${purchase.cropName} from ${purchase.farmerName}`,
                partyId: purchase.farmerId,
                partyName: purchase.farmerName,
                partyCategory: 'Farmer',
                debit: 0,
                credit: Number(purchase.totalAmount),
                runningBalance: 0,
                expectedPaymentDate: purchase.expectedPaymentDate,
                status: 'Unpaid',
                settledAmount: 0,
                outstandingAmount: Number(purchase.totalAmount),
              };
              createMiddlemanLedgerApi(newLedger)
                .then((savedLedger) => {
                  if (savedLedger && (savedLedger.ledgerId || savedLedger.id)) {
                    setLedger((current) =>
                      current.map((l) => (l.ledgerId === newLedger.ledgerId ? { ...l, ...savedLedger } : l))
                    );
                  }
                })
                .catch(() => { });
              return [newLedger, ...prev];
            });

            addNotification({
              title: 'Purchase Confirmed & Stock Added',
              description: `Batch ${resolvedStockId || purchase.purchaseId} added to inventory: ${purchase.quantity} ${purchase.unit || 'Qtl'} ${purchase.cropName}.`,
              category: 'Inventory Updated',
              relatedId: resolvedStockId || purchase.purchaseId,
              partyName: purchase.farmerName,
              actionUrl: '/middleman/inventory',
            });
          }
        }

        // 3. Handle Vendor Sale Confirmation -> Deducts stock via FIFO & records in Ledger
        if (confItem.transactionType === 'Vendor Sale') {
          const sale = vendorSales.find((s) => s.saleId === confItem.transactionId);
          if (sale) {
            // Allocate stock from inventory batches via FIFO
            const cropBatches = inventory.filter((b) => b.cropName === sale.cropName);
            const { allocatedBatches, cogs } = allocateInventoryFIFO(cropBatches, sale.quantity);

            // Deduct from batches
            setInventory((prev) =>
              prev.map((batch) => {
                const allocation = allocatedBatches.find((a) => a.stockId === batch.stockId);
                if (allocation) {
                  const newSold = (batch.soldQuantity || 0) + allocation.allocatedQuantity;
                  const newAvail = Math.max(0, (batch.purchasedQuantity || 0) - newSold);
                  const updatedStatus = newAvail <= 0 ? 'Exhausted' : newAvail <= 30 ? 'Low Stock' : 'In Stock';
                  updateMiddlemanInventoryBatchApi(batch.stockId, {
                    availableQuantity: newAvail,
                    soldQuantity: newSold,
                    status: updatedStatus,
                    godownLocation: batch.godownLocation,
                  }).catch(() => { });
                  return {
                    ...batch,
                    soldQuantity: newSold,
                    availableQuantity: newAvail,
                    status: updatedStatus,
                  };
                }
                return batch;
              })
            );

            // Update sale record with confirmed status & calculated COGS
            setVendorSales((prev) =>
              prev.map((s) =>
                s.saleId === sale.saleId
                  ? {
                    ...s,
                    otpStatus: 'Confirmed',
                    status: 'Completed',
                    confirmationDate: now,
                    cogs,
                  }
                  : s
              )
            );

            // Update Vendor stats
            setVendors((prev) =>
              prev.map((v) =>
                v.vendorId === sale.vendorId
                  ? {
                    ...v,
                    totalPurchases: (v.totalPurchases || 0) + 1,
                    totalPurchaseValue: (v.totalPurchaseValue || 0) + Number(sale.totalAmount),
                    outstandingReceivables: (v.outstandingReceivables || 0) + Number(sale.totalAmount),
                  }
                  : v
              )
            );

            // Add or update Ledger entry (Receivable from Vendor)
            setLedger((prev) => {
              const exists = prev.find((l) => l.transactionId === sale.saleId);
              if (exists) {
                const total = exists.debit > 0 ? exists.debit : Number(sale.totalAmount);
                const settled = Number(exists.settledAmount) || 0;
                const outstanding = exists.outstandingAmount !== undefined ? Number(exists.outstandingAmount) : Math.max(0, total - settled);
                const status = calculatePaymentStatus(total, settled, outstanding, exists.status);
                return prev.map((l) =>
                  l.transactionId === sale.saleId
                    ? { ...l, status }
                    : l
                );
              }
              const newLedger = {
                ledgerId: generateId('LED'),
                date: sale.salesDate || now.slice(0, 10),
                transactionId: sale.saleId,
                description: `Sale of ${sale.quantity} ${sale.unit || 'Qtl'} ${sale.cropName} to ${sale.businessName}`,
                partyId: sale.vendorId,
                partyName: sale.businessName,
                partyCategory: 'Vendor',
                debit: Number(sale.totalAmount),
                credit: 0,
                runningBalance: 0,
                expectedPaymentDate: sale.expectedPaymentDate,
                status: 'Unpaid',
                settledAmount: 0,
                outstandingAmount: Number(sale.totalAmount),
              };
              createMiddlemanLedgerApi(newLedger)
                .then((savedLedger) => {
                  if (savedLedger && (savedLedger.ledgerId || savedLedger.id)) {
                    setLedger((current) =>
                      current.map((l) => (l.ledgerId === newLedger.ledgerId ? { ...l, ...savedLedger } : l))
                    );
                  }
                })
                .catch(() => { });
              return [newLedger, ...prev];
            });

            addNotification({
              title: 'Vendor Sale Confirmed',
              description: `${sale.quantity} ${sale.unit || 'Qtl'} ${sale.cropName} confirmed by ${sale.businessName}. Stock updated.`,
              category: 'Transaction Completed',
              relatedId: sale.saleId,
              partyName: sale.businessName,
              actionUrl: '/middleman/sales-history',
            });
          }
        }

        // 4. Handle Customer Sale Confirmation -> Deducts stock & records in Ledger
        if (confItem.transactionType === 'Customer Sale') {
          const sale = customerSales.find((s) => s.saleId === confItem.transactionId);
          if (sale) {
            const cropBatches = inventory.filter((b) => b.cropName === sale.cropName);
            const { allocatedBatches, cogs } = allocateInventoryFIFO(cropBatches, sale.quantity);

            setInventory((prev) =>
              prev.map((batch) => {
                const allocation = allocatedBatches.find((a) => a.stockId === batch.stockId);
                if (allocation) {
                  const newSold = (batch.soldQuantity || 0) + allocation.allocatedQuantity;
                  const newAvail = Math.max(0, (batch.purchasedQuantity || 0) - newSold);
                  const updatedStatus = newAvail <= 0 ? 'Exhausted' : newAvail <= 30 ? 'Low Stock' : 'In Stock';
                  updateMiddlemanInventoryBatchApi(batch.stockId, {
                    availableQuantity: newAvail,
                    soldQuantity: newSold,
                    status: updatedStatus,
                    godownLocation: batch.godownLocation,
                  }).catch(() => { });
                  return {
                    ...batch,
                    soldQuantity: newSold,
                    availableQuantity: newAvail,
                    status: updatedStatus,
                  };
                }
                return batch;
              })
            );

            setCustomerSales((prev) =>
              prev.map((s) =>
                s.saleId === sale.saleId
                  ? {
                    ...s,
                    otpStatus: 'Confirmed',
                    status: 'Completed',
                    confirmationDate: now,
                    cogs,
                  }
                  : s
              )
            );

            setCustomers((prev) =>
              prev.map((c) =>
                c.customerId === sale.customerId
                  ? {
                    ...c,
                    totalPurchases: (c.totalPurchases || 0) + 1,
                    totalPurchaseValue: (c.totalPurchaseValue || 0) + Number(sale.finalAmount),
                    outstandingReceivables: (c.outstandingReceivables || 0) + Number(sale.finalAmount),
                  }
                  : c
              )
            );

            // Add or update Ledger entry (Receivable from Customer)
            setLedger((prev) => {
              const exists = prev.find((l) => l.transactionId === sale.saleId);
              if (exists) {
                const total = exists.debit > 0 ? exists.debit : Number(sale.finalAmount);
                const settled = Number(exists.settledAmount) || 0;
                const outstanding = exists.outstandingAmount !== undefined ? Number(exists.outstandingAmount) : Math.max(0, total - settled);
                const status = calculatePaymentStatus(total, settled, outstanding, exists.status);
                return prev.map((l) =>
                  l.transactionId === sale.saleId
                    ? { ...l, status }
                    : l
                );
              }
              const newLedger = {
                ledgerId: generateId('LED'),
                date: sale.salesDate || now.slice(0, 10),
                transactionId: sale.saleId,
                description: `Sale of ${sale.quantity} ${sale.unit || 'Qtl'} ${sale.cropName} to ${sale.customerName}`,
                partyId: sale.customerId,
                partyName: sale.customerName,
                partyCategory: 'Customer',
                debit: Number(sale.finalAmount),
                credit: 0,
                runningBalance: 0,
                expectedPaymentDate: sale.expectedPaymentDate,
                status: 'Unpaid',
                settledAmount: 0,
                outstandingAmount: Number(sale.finalAmount),
              };
              createMiddlemanLedgerApi(newLedger)
                .then((savedLedger) => {
                  if (savedLedger && (savedLedger.ledgerId || savedLedger.id)) {
                    setLedger((current) =>
                      current.map((l) => (l.ledgerId === newLedger.ledgerId ? { ...l, ...savedLedger } : l))
                    );
                  }
                })
                .catch(() => { });
              return [newLedger, ...prev];
            });

            addNotification({
              title: 'Customer Sale Confirmed',
              description: `${sale.quantity} ${sale.unit || 'Qtl'} ${sale.cropName} delivery confirmed by ${sale.customerName}.`,
              category: 'Customer Purchase Confirmation',
              relatedId: sale.saleId,
              partyName: sale.customerName,
              actionUrl: '/middleman/sales-history',
            });
          }
        }
      }, [confirmations, purchases, vendorSales, customerSales, inventory, addNotification]);

      // Reject Transaction Action
      const rejectTransaction = useCallback((confirmationId, reason = 'Verification rejected by party.') => {
        const confItem = confirmations.find((c) => c.confirmationId === confirmationId || c.id === confirmationId);
        if (!confItem) return;

        const targetId = confItem.confirmationId || confItem.id || confirmationId;
        rejectMiddlemanOtpApi(targetId, reason).catch(() => null);

        setConfirmations((prev) =>
          prev.map((c) =>
            (c.confirmationId === confItem.confirmationId || (confItem.id && c.id === confItem.id))
              ? { ...c, otpStatus: 'Rejected', notes: `${c.notes} [Rejected: ${reason}]` }
              : c
          )
        );

        if (confItem.transactionType === 'Farmer Purchase') {
          setPurchases((prev) =>
            prev.map((p) =>
              p.purchaseId === confItem.transactionId
                ? { ...p, otpStatus: 'Rejected', status: 'Cancelled' }
                : p
            )
          );
        } else if (confItem.transactionType === 'Vendor Sale') {
          setVendorSales((prev) =>
            prev.map((s) =>
              s.saleId === confItem.transactionId
                ? { ...s, otpStatus: 'Rejected', status: 'Cancelled' }
                : s
            )
          );
        } else if (confItem.transactionType === 'Customer Sale') {
          setCustomerSales((prev) =>
            prev.map((s) =>
              s.saleId === confItem.transactionId
                ? { ...s, otpStatus: 'Rejected', status: 'Cancelled' }
                : s
            )
          );
        }

        addNotification({
          title: 'Transaction Verification Rejected',
          description: `${confItem.transactionType} ${confItem.transactionId} rejected: ${reason}`,
          category: 'Transaction Completed',
          relatedId: confItem.transactionId,
          partyName: confItem.partyName,
          priority: 'high',
          actionUrl: '/middleman/confirmations',
        });
      }, [confirmations, addNotification]);

      // Inventory Batch Actions
      const addInventoryBatch = useCallback(async (data) => {
        const stockId = generateId('STK');
        const purchasedQty = Number(data.purchasedQuantity ?? data.quantity ?? 0);
        const rate = Number(data.purchaseRate ?? data.rate ?? 0);
        const charges = Number(data.allocatedCharges ?? data.additionalCharges ?? 0);
        const newBatch = {
          stockId,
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
        setInventory((prev) => [newBatch, ...prev]);
        try {
          const saved = await createMiddlemanInventoryBatchApi(newBatch);
          if (saved && (saved.stockId || saved.id)) {
            setInventory((prev) =>
              prev.map((b) => (b.stockId === stockId ? { ...b, ...saved } : b))
            );
            return saved;
          }
        } catch (err) {
          console.warn('Syncing inventory batch issue:', err);
        }
        return newBatch;
      }, []);

      const updateInventoryBatch = useCallback(async (id, data) => {
        setInventory((prev) =>
          prev.map((b) => (b.stockId === id || b.id === id ? { ...b, ...data } : b))
        );
        try {
          const saved = await updateMiddlemanInventoryBatchApi(id, data);
          if (saved) {
            setInventory((prev) =>
              prev.map((b) => (b.stockId === id || b.id === id ? { ...b, ...saved } : b))
            );
          }
        } catch (err) {
          console.warn('Updating inventory batch issue:', err);
        }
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

        const nowIso = new Date().toISOString().replace('T', ' ').slice(0, 16);
        const refCode = extra.referenceNo || extra.transactionId || `REF-${Date.now().toString().slice(-6)}`;

        setLedger((prev) =>
          prev.map((item) => {
            if (
              item.ledgerId === ledgerId ||
              item.id === ledgerId ||
              (numericId && item.id === numericId)
            ) {
              const total = item.originalAmount ?? (item.debit > 0 ? item.debit : item.credit);
              const newSettled = (Number(item.settledAmount) || 0) + amountNum;
              const newOutstanding = Math.max(0, total - newSettled);
              const newStatus = calculatePaymentStatus(total, newSettled, newOutstanding, item.status);
              const installment = {
                id: generateId('PMT'),
                paymentCode: `PAY-MM-${Date.now().toString().slice(-4)}`,
                ledgerId: item.id || item.ledgerId,
                transactionId: item.transactionId,
                partyCategory: item.partyCategory,
                partyId: item.partyId,
                partyName: item.partyName,
                paymentDirection: item.partyCategory === 'Farmer' ? 'Paid' : 'Received',
                originalAmount: total,
                paymentAmount: amountNum,
                totalPaidAfter: newSettled,
                balanceAfter: newOutstanding,
                paymentMode: extra.paymentMode || item.paymentMode || 'NEFT / RTGS',
                referenceNo: refCode,
                status: 'Successful',
                notes: extra.notes || '',
                paymentDate: nowIso,
              };
              return {
                ...item,
                settledAmount: newSettled,
                paidAmount: newSettled,
                outstandingAmount: newOutstanding,
                status: newStatus,
                paymentMode: extra.paymentMode || item.paymentMode || 'NEFT / RTGS',
                referenceNo: refCode,
                description: extra.notes
                  ? `${item.description || ''} | ${extra.paymentMode || 'Settlement'}: ${extra.notes}`
                  : item.description,
                paymentHistory: [installment, ...(item.paymentHistory || [])],
              };
            }
            return item;
          })
        );

        // Synchronously update purchases/sales and party dues in frontend state
        if (targetEntry) {
          const txnId = targetEntry.transactionId;
          const partyCat = targetEntry.partyCategory;
          const partyId = targetEntry.partyId;
          const pmtInst = {
            id: generateId('PMT'),
            paymentCode: `PAY-MM-${Date.now().toString().slice(-4)}`,
            transactionId: txnId,
            paymentAmount: amountNum,
            paymentMode: extra.paymentMode || 'NEFT / RTGS',
            referenceNo: refCode,
            status: 'Successful',
            notes: extra.notes || '',
            paymentDate: nowIso,
          };

          if (partyCat === 'Farmer') {
            if (txnId) {
              setPurchases((prev) =>
                prev.map((p) => {
                  if (p.purchaseId === txnId || p.purchaseCode === txnId) {
                    const total = Number(p.totalAmount) || 0;
                    const newPaid = (Number(p.paidAmount) || 0) + amountNum;
                    const newBal = Math.max(0, total - newPaid);
                    return {
                      ...p,
                      paidAmount: newPaid,
                      outstandingAmount: newBal,
                      paymentStatus: calculatePaymentStatus(total, newPaid, newBal, p.status),
                      paymentHistory: [{ ...pmtInst, balanceAfter: newBal }, ...(p.paymentHistory || [])],
                    };
                  }
                  return p;
                })
              );
            }
            if (partyId) {
              setFarmers((prev) =>
                prev.map((f) => {
                  if (f.farmerId === partyId || String(f.id) === partyId || f.name === targetEntry.partyName) {
                    const newPayable = Math.max(0, (Number(f.outstandingPayables) || 0) - amountNum);
                    const newPaid = (Number(f.totalPaid) || 0) + amountNum;
                    return { ...f, outstandingPayables: newPayable, totalPaid: newPaid };
                  }
                  return f;
                })
              );
            }
          } else if (partyCat === 'Vendor') {
            if (txnId) {
              setVendorSales((prev) =>
                prev.map((s) => {
                  if (s.saleId === txnId) {
                    const total = Number(s.totalAmount) || 0;
                    const newPaid = (Number(s.paidAmount) || 0) + amountNum;
                    const newBal = Math.max(0, total - newPaid);
                    return {
                      ...s,
                      paidAmount: newPaid,
                      outstandingAmount: newBal,
                      paymentStatus: calculatePaymentStatus(total, newPaid, newBal, s.status),
                      paymentHistory: [{ ...pmtInst, balanceAfter: newBal }, ...(s.paymentHistory || [])],
                    };
                  }
                  return s;
                })
              );
            }
            if (partyId) {
              setVendors((prev) =>
                prev.map((v) => {
                  if (v.vendorId === partyId || String(v.id) === partyId || v.businessName === targetEntry.partyName) {
                    const newRec = Math.max(0, (Number(v.outstandingReceivables) || 0) - amountNum);
                    const newReceived = (Number(v.totalReceived) || 0) + amountNum;
                    return { ...v, outstandingReceivables: newRec, totalReceived: newReceived };
                  }
                  return v;
                })
              );
            }
          } else if (partyCat === 'Customer') {
            if (txnId) {
              setCustomerSales((prev) =>
                prev.map((s) => {
                  if (s.saleId === txnId) {
                    const total = Number(s.finalAmount ?? s.totalAmount ?? 0);
                    const newPaid = (Number(s.paidAmount) || 0) + amountNum;
                    const newBal = Math.max(0, total - newPaid);
                    return {
                      ...s,
                      paidAmount: newPaid,
                      outstandingAmount: newBal,
                      paymentStatus: calculatePaymentStatus(total, newPaid, newBal, s.status),
                      paymentHistory: [{ ...pmtInst, balanceAfter: newBal }, ...(s.paymentHistory || [])],
                    };
                  }
                  return s;
                })
              );
            }
            if (partyId) {
              setCustomers((prev) =>
                prev.map((c) => {
                  if (c.customerId === partyId || String(c.id) === partyId || c.name === targetEntry.partyName) {
                    const newRec = Math.max(0, (Number(c.outstandingReceivables) || 0) - amountNum);
                    const newReceived = (Number(c.totalReceived) || 0) + amountNum;
                    return { ...c, outstandingReceivables: newRec, totalReceived: newReceived };
                  }
                  return c;
                })
              );
            }
          }
        }

        try {
          const saved = await settleMiddlemanLedgerApi(numericId || ledgerId, amountNum, {
            ...extra,
            id: numericId,
          });

          if (saved && (saved.ledgerId || saved.id)) {
            setLedger((prev) =>
              prev.map((item) =>
                item.ledgerId === saved.ledgerId || (numericId && item.id === numericId)
                  ? { ...item, ...saved }
                  : item
              )
            );
          }

          // Trigger full cross-screen synchronization across all Middleman domain entities
          await Promise.allSettled([
            typeof refreshLedger === 'function' ? refreshLedger() : Promise.resolve(),
            typeof refreshPurchases === 'function' ? refreshPurchases() : Promise.resolve(),
            typeof refreshVendorSales === 'function' ? refreshVendorSales() : Promise.resolve(),
            typeof refreshCustomerSales === 'function' ? refreshCustomerSales() : Promise.resolve(),
            typeof refreshFarmers === 'function' ? refreshFarmers() : Promise.resolve(),
            typeof refreshVendors === 'function' ? refreshVendors() : Promise.resolve(),
            typeof refreshCustomers === 'function' ? refreshCustomers() : Promise.resolve(),
            typeof refreshDashboard === 'function' ? refreshDashboard() : Promise.resolve(),
          ]);

          return { success: true, saved };
        } catch (err) {
          console.warn('settleMiddlemanLedgerApi error:', err);
          throw err;
        }
      }, [
        ledger,
        refreshLedger,
        refreshPurchases,
        refreshVendorSales,
        refreshCustomerSales,
        refreshFarmers,
        refreshVendors,
        refreshCustomers,
        refreshDashboard,
      ]);

      // Live Reconciled Datasets with Payment Status, Outstandings, and History
      const enrichedPurchases = useMemo(() => {
        return purchases.map((p) => {
          const total = Number(p.totalAmount) || 0;
          const matchingLedgers = ledger.filter(
            (l) => l.transactionId === p.purchaseId || l.transactionId === p.id || (p.purchaseCode && l.transactionId === p.purchaseCode)
          );
          const paidFromLedger = matchingLedgers.reduce((sum, l) => sum + (Number(l.settledAmount) || 0), 0);
          const paid = Math.max(Number(p.paidAmount) || 0, paidFromLedger);
          const outstanding = matchingLedgers.length > 0 && matchingLedgers[0].outstandingAmount !== undefined
            ? Number(matchingLedgers[0].outstandingAmount)
            : Math.max(0, total - paid);
          const status = calculatePaymentStatus(total, paid, outstanding, p.status);
          const paymentHistory = (matchingLedgers[0]?.paymentHistory && matchingLedgers[0].paymentHistory.length > 0)
            ? matchingLedgers[0].paymentHistory
            : (p.paymentHistory || []);

          return {
            ...p,
            paidAmount: paid,
            outstandingAmount: outstanding,
            paymentStatus: status,
            paymentHistory,
          };
        });
      }, [purchases, ledger]);

      const enrichedVendorSales = useMemo(() => {
        return vendorSales.map((s) => {
          const total = Number(s.totalAmount ?? s.finalAmount ?? 0);
          const matchingLedgers = ledger.filter(
            (l) => l.transactionId === s.saleId || l.transactionId === s.id
          );
          const paidFromLedger = matchingLedgers.reduce((sum, l) => sum + (Number(l.settledAmount) || 0), 0);
          const paid = Math.max(Number(s.paidAmount) || 0, paidFromLedger);
          const outstanding = matchingLedgers.length > 0 && matchingLedgers[0].outstandingAmount !== undefined
            ? Number(matchingLedgers[0].outstandingAmount)
            : Math.max(0, total - paid);
          const status = calculatePaymentStatus(total, paid, outstanding, s.status);
          const paymentHistory = (matchingLedgers[0]?.paymentHistory && matchingLedgers[0].paymentHistory.length > 0)
            ? matchingLedgers[0].paymentHistory
            : (s.paymentHistory || []);

          return {
            ...s,
            paidAmount: paid,
            outstandingAmount: outstanding,
            paymentStatus: status,
            paymentHistory,
          };
        });
      }, [vendorSales, ledger]);

      const enrichedCustomerSales = useMemo(() => {
        return customerSales.map((s) => {
          const total = Number(s.finalAmount ?? s.totalAmount ?? 0);
          const matchingLedgers = ledger.filter(
            (l) => l.transactionId === s.saleId || l.transactionId === s.id
          );
          const paidFromLedger = matchingLedgers.reduce((sum, l) => sum + (Number(l.settledAmount) || 0), 0);
          const paid = Math.max(Number(s.paidAmount) || 0, paidFromLedger);
          const outstanding = matchingLedgers.length > 0 && matchingLedgers[0].outstandingAmount !== undefined
            ? Number(matchingLedgers[0].outstandingAmount)
            : Math.max(0, total - paid);
          const status = calculatePaymentStatus(total, paid, outstanding, s.status);
          const paymentHistory = (matchingLedgers[0]?.paymentHistory && matchingLedgers[0].paymentHistory.length > 0)
            ? matchingLedgers[0].paymentHistory
            : (s.paymentHistory || []);

          return {
            ...s,
            paidAmount: paid,
            outstandingAmount: outstanding,
            paymentStatus: status,
            paymentHistory,
          };
        });
      }, [customerSales, ledger]);

      const enrichedFarmers = useMemo(() => {
        return farmers.map((f) => {
          const farmerPurchases = enrichedPurchases.filter(
            (p) => p.farmerId === f.farmerId || (f.id && p.farmerId === String(f.id)) || p.farmerName === f.name
          );
          const totalCount = farmerPurchases.length || Number(f.totalPurchases || 0);
          const totalQty = farmerPurchases.reduce((sum, p) => sum + (Number(p.quantity) || 0), 0) || Number(f.totalQuantityPurchased || 0);
          const totalVal = farmerPurchases.reduce((sum, p) => sum + (Number(p.totalAmount) || 0), 0) || Number(f.totalPurchaseValue || 0);
          const totalPaid = farmerPurchases.reduce((sum, p) => sum + (Number(p.paidAmount) || 0), 0);

          const farmerLedgers = ledger.filter(
            (l) => (l.partyCategory === 'Farmer') && (l.partyId === f.farmerId || (f.id && l.partyId === String(f.id)) || l.partyName === f.name)
          );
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
      }, [farmers, enrichedPurchases, ledger]);

      const enrichedVendors = useMemo(() => {
        return vendors.map((v) => {
          const vSales = enrichedVendorSales.filter(
            (s) => s.vendorId === v.vendorId || (v.id && s.vendorId === String(v.id)) || s.businessName === v.businessName
          );
          const totalCount = vSales.length || Number(v.totalPurchases || 0);
          const totalVal = vSales.reduce((sum, s) => sum + (Number(s.totalAmount ?? s.finalAmount) || 0), 0) || Number(v.totalPurchaseValue || 0);
          const totalRec = vSales.reduce((sum, s) => sum + (Number(s.paidAmount) || 0), 0);

          const vLedgers = ledger.filter(
            (l) => (l.partyCategory === 'Vendor') && (l.partyId === v.vendorId || (v.id && l.partyId === String(v.id)) || l.partyName === v.businessName)
          );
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
      }, [vendors, enrichedVendorSales, ledger]);

      const enrichedCustomers = useMemo(() => {
        return customers.map((c) => {
          const cSales = enrichedCustomerSales.filter(
            (s) => s.customerId === c.customerId || (c.id && s.customerId === String(c.id)) || s.customerName === c.name
          );
          const totalCount = cSales.length || Number(c.totalPurchases || 0);
          const totalVal = cSales.reduce((sum, s) => sum + (Number(s.finalAmount ?? s.totalAmount) || 0), 0) || Number(c.totalPurchaseValue || 0);
          const totalRec = cSales.reduce((sum, s) => sum + (Number(s.paidAmount) || 0), 0);

          const cLedgers = ledger.filter(
            (l) => (l.partyCategory === 'Customer') && (l.partyId === c.customerId || (c.id && l.partyId === String(c.id)) || l.partyName === c.name)
          );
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
      }, [customers, enrichedCustomerSales, ledger]);

      // Compute Live Dashboard Metrics
      const dashboardMetrics = useMemo(() => {
        const totalFarmers = enrichedFarmers.length;
        const totalVendors = enrichedVendors.length;
        const totalCustomers = enrichedCustomers.length;

        const confirmedPurchases = enrichedPurchases.filter((p) => p.otpStatus === 'Confirmed');
        const totalPurchasesCount = confirmedPurchases.length;
        const totalPurchaseValue = confirmedPurchases.reduce((acc, p) => acc + (Number(p.totalAmount) || 0), 0);

        const confirmedVendorSales = enrichedVendorSales.filter((s) => s.otpStatus === 'Confirmed');
        const confirmedCustomerSales = enrichedCustomerSales.filter((s) => s.otpStatus === 'Confirmed');
        const totalSalesCount = confirmedVendorSales.length + confirmedCustomerSales.length;

        const vendorSalesVal = confirmedVendorSales.reduce((acc, s) => acc + (Number(s.totalAmount) || 0), 0);
        const customerSalesVal = confirmedCustomerSales.reduce((acc, s) => acc + (Number(s.finalAmount) || 0), 0);
        const totalSalesValue = vendorSalesVal + customerSalesVal;

        const availableInventory = inventory.reduce((acc, b) => acc + (Number(b.availableQuantity) || 0), 0);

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
        const totalCogs =
          confirmedVendorSales.reduce((acc, s) => acc + (Number(s.cogs) || 0), 0) +
          confirmedCustomerSales.reduce((acc, s) => acc + (Number(s.cogs) || 0), 0);

        const otherExpenses = 35000; // standard operating demo expenses (godown rent, handling)
        const { grossProfit, marginPercentage } = calculateGrossProfit(totalSalesValue, totalCogs, otherExpenses);
        const { netOutstanding } = calculateOutstandingPosition(totalReceivables, totalPayables);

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
          grossProfit,
          marginPercentage,
          netOutstanding,
          totalCogs,
        };
      }, [enrichedFarmers, enrichedVendors, enrichedCustomers, enrichedPurchases, enrichedVendorSales, enrichedCustomerSales, inventory, ledger]);

      // Reset to initial demo dataset
      const resetToDemoData = useCallback(() => {
        localStorage.removeItem(`${STORAGE_KEY}_profile`);
        localStorage.removeItem(`${STORAGE_KEY}_farmers`);
        localStorage.removeItem(`${STORAGE_KEY}_vendors`);
        localStorage.removeItem(`${STORAGE_KEY}_customers`);
        localStorage.removeItem(`${STORAGE_KEY}_purchases`);
        localStorage.removeItem(`${STORAGE_KEY}_inventory`);
        localStorage.removeItem(`${STORAGE_KEY}_vendor_sales`);
        localStorage.removeItem(`${STORAGE_KEY}_customer_sales`);
        localStorage.removeItem(`${STORAGE_KEY}_confirmations`);
        localStorage.removeItem(`${STORAGE_KEY}_ledger`);
        localStorage.removeItem(`${STORAGE_KEY}_notifications`);

        setProfile(INITIAL_PROFILE);
        setFarmers(INITIAL_FARMERS);
        setVendors(INITIAL_VENDORS);
        setCustomers(INITIAL_CUSTOMERS);
        setPurchases(INITIAL_PURCHASES);
        setInventory(INITIAL_INVENTORY_BATCHES);
        setVendorSales(INITIAL_VENDOR_SALES);
        setCustomerSales(INITIAL_CUSTOMER_SALES);
        setConfirmations(INITIAL_CONFIRMATIONS);
        setLedger(INITIAL_LEDGER_ENTRIES);
        setNotifications(INITIAL_NOTIFICATIONS);
      }, []);

      const value = {
        profile,
        updateProfile,
        refreshProfile,
        dashboardData,
        refreshDashboard,
        farmers: enrichedFarmers,
        rawFarmers: farmers,
        refreshFarmers,
        addFarmer,
        updateFarmer,
        vendors: enrichedVendors,
        rawVendors: vendors,
        refreshVendors,
        addVendor,
        updateVendor,
        customers: enrichedCustomers,
        rawCustomers: customers,
        refreshCustomers,
        addCustomer,
        updateCustomer,
        purchases: enrichedPurchases,
        rawPurchases: purchases,
        refreshPurchases,
        createPurchase,
        vendorSales: enrichedVendorSales,
        rawVendorSales: vendorSales,
        refreshVendorSales,
        createVendorSale,
        customerSales: enrichedCustomerSales,
        rawCustomerSales: customerSales,
        refreshCustomerSales,
        createCustomerSale,
        inventory,
        addInventoryBatch,
        updateInventoryBatch,
        refreshInventory,
        confirmations,
        confirmTransaction,
        rejectTransaction,
        refreshConfirmations,
        ledger,
        addLedgerEntry,
        updateLedgerEntry,
        settleLedgerEntry,
        refreshLedger,
        notifications,
        addNotification,
        markNotificationAsRead,
        markAllNotificationsAsRead,
        deleteNotification,
        refreshNotifications,
        dashboardMetrics,
        resetToDemoData,
      };

      return<MiddlemanContext.Provider value={ value } > { children }</MiddlemanContext.Provider >;
    };

    export default MiddlemanProvider;
