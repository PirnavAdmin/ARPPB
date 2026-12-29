import React, { useState, useMemo, useEffect, useCallback, useRef } from 'react';
import { createPortal } from 'react-dom';
import { useLocation, useNavigate } from 'react-router-dom';
import {
  ShoppingCart,
  Building2,
  Store,
  Plus,
  X,
  Check,
  XCircle,
  Loader2,
  AlertTriangle,
  Calendar,
  RotateCcw,
  RefreshCw,
  FileText,
  MapPin,
  Phone,
  Mail,
  CheckCircle2,
  ArrowRight,
  Printer,
} from 'lucide-react';
import { toast } from 'sonner';
import { useMiddleman } from '../../../context/middleman';
import { printDocumentSummary } from '../../../utils/exportUtils';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { PurchaseHistoryTable } from '../components/history/PurchaseHistoryTable';
import { VendorSalesTable } from '../components/history/VendorSalesTable';
import { CustomerSalesTable } from '../components/history/CustomerSalesTable';
import { VendorOrderTransportSection } from '../components/history/VendorOrderTransportSection';
import CustomerOrderFulfilmentTimeline, {
  VALID_MIDDLEMAN_FULFILMENT_TRANSITIONS,
  normalizeMiddlemanPipelineStatus,
} from '../components/history/CustomerOrderFulfilmentTimeline';
import { CustomerPaymentVerificationSection } from '../components/history/CustomerPaymentVerificationSection';
import { VendorPaymentVerificationSection } from '../components/history/VendorPaymentVerificationSection';
import { FarmerTransportTrackingSection } from '../components/history/FarmerTransportTrackingSection';
import { SearchInput } from '../components/common/SearchInput';
import { FilterDropdown } from '../components/common/FilterDropdown';
import { Pagination } from '../components/common/Pagination';
import { SectionCard } from '../components/common/SectionCard';
import { StatusBadge } from '../components/common/StatusBadge';
import { ConfirmDialog } from '../components/common/ConfirmDialog';
import { CROP_LIST } from '../../../utils/middleman/transactionHelpers';
import { formatINR, formatDate, formatQuantity } from '../../../utils/middleman/formatters';
import { isDateInRange } from '../../../utils/formatDate';
import { fetchMiddlemanPurchaseByIdApi } from '../../../services/middlemanPurchaseService';
import { fetchMiddlemanVendorSaleByIdApi } from '../../../services/middlemanVendorService';
import { fetchMiddlemanCustomerSaleByIdApi } from '../../../services/middlemanCustomerService';
import {
  fetchMiddlemanIncomingOrdersApi,
  fetchMiddlemanIncomingOrderByIdApi,
  acceptMiddlemanIncomingOrderApi,
  rejectMiddlemanIncomingOrderApi,
  updateMiddlemanIncomingFulfilmentStatusApi,
  normalizeIncomingOrderStatus,
} from '../../../services/middlemanIncomingOrderService';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../utils/middleman/paymentStatusHelpers';
import CentralizedTransactionsPanel from '../../../components/shared/transactions/CentralizedTransactionsPanel';

const ORDER_DECISION_FILTERS = ['ALL', 'Pending', 'Accepted', 'Rejected', 'Draft'];
const DATE_RANGE_PRESETS = [
  'All Time',
  'Today',
  'Last 7 Days',
  'Last 30 Days',
  'This Month',
  'Last Month',
  'Custom Range',
];
const MIN_REJECTION_REASON_LENGTH = 3;
const MAX_REJECTION_REASON_LENGTH = 500;

function mapLegacySaleToHistoryOrder(sale, isCustomer) {
  const status = String(sale.status || '').trim().toLowerCase();
  const otpStatus = String(sale.otpStatus || '').trim().toLowerCase();
  const decisionStatus =
    status === 'draft' || otpStatus === 'draft'
      ? 'Draft'
      : [
          'completed',
          'confirmed',
          'accepted',
          'processing',
          'packed',
          'shipped',
          'dispatched',
          'in transit',
          'delivered',
        ].includes(status) || ['confirmed', 'verified'].includes(otpStatus)
      ? 'Accepted'
      : ['cancelled', 'rejected'].includes(status) || otpStatus === 'rejected'
      ? 'Rejected'
      : 'Pending';
  const saleId = sale.saleId || sale.saleCode || String(sale.id ?? '');

  return {
    ...sale,
    id: sale.id ?? saleId,
    orderId: sale.id ?? saleId,
    orderCode: saleId,
    saleId,
    orderDate: sale.salesDate,
    salesDate: sale.salesDate,
    orderSource: sale.orderSource || 'Middleman Portal',
    orderStatus: decisionStatus,
    decisionStatus,
    productName: sale.productName || sale.cropName,
    unitPrice: sale.unitPrice ?? sale.rate ?? sale.price,
    totalAmount: sale.totalAmount ?? sale.finalAmount,
    dueAmount: sale.dueAmount ?? sale.outstandingAmount,
    isCustomer,
    isLegacySale: true,
  };
}

function combineHistoryOrders(incomingOrders, legacySales, isCustomer) {
  const incomingCodes = new Set(
    incomingOrders
      .map((order) => String(order.saleId || order.orderCode || '').trim().toLowerCase())
      .filter(Boolean)
  );
  const legacyOrders = legacySales
    .map((sale) => mapLegacySaleToHistoryOrder(sale, isCustomer))
    .filter((sale) => !incomingCodes.has(sale.saleId.trim().toLowerCase()));

  return [...incomingOrders, ...legacyOrders].sort(
    (a, b) => new Date(b.orderDate || b.salesDate || 0) - new Date(a.orderDate || a.salesDate || 0)
  );
}

export const SalesHistoryPage = () => {
  const location = useLocation();
  const navigate = useNavigate();
  const {
    purchases,
    vendorSales,
    customerSales,
    loadingStates,
    refreshPurchases,
    refreshVendorSales,
    refreshCustomerSales,
    deletePurchase,
    deleteVendorSale,
    deleteCustomerSale,
    refreshInventory,
    refreshLedger,
    settleLedgerEntry,
  } = useMiddleman();
  const [vendorSubView, setVendorSubView] = useState('orders'); // 'orders' | 'centralized'
  const [centralRefreshKey, setCentralRefreshKey] = useState(0);

  // Active tab: 'farmer' (1st), 'vendor' (2nd), or 'customer' (3rd)
  const [activeTab, setActiveTab] = useState(() => {
    if (location.state?.activeTab === 'vendor') return 'vendor';
    if (location.state?.activeTab === 'customer') return 'customer';
    return 'farmer';
  });

  // Incoming Vendor Orders state (source = 'vendor')
  const [vendorOrders, setVendorOrders] = useState([]);
  const [isLoadingVendorOrders, setIsLoadingVendorOrders] = useState(false);
  const [vendorOrdersError, setVendorOrdersError] = useState(null);

  // Incoming Customer Orders state (source = 'customer')
  const [customerOrders, setCustomerOrders] = useState([]);
  const [isLoadingCustomerOrders, setIsLoadingCustomerOrders] = useState(false);
  const [customerOrdersError, setCustomerOrdersError] = useState(null);

  const [searchTerm, setSearchTerm] = useState(location.state?.partyFilter || '');
  const [cropFilter, setCropFilter] = useState('ALL');
  const [otpFilter, setOtpFilter] = useState('ALL');
  const [decisionFilter, setDecisionFilter] = useState('ALL');
  const [datePreset, setDatePreset] = useState('All Time');
  const [customFromDate, setCustomFromDate] = useState('');
  const [customToDate, setCustomToDate] = useState('');
  const [currentPage, setCurrentPage] = useState(1);
  const [isRefreshingTab, setIsRefreshingTab] = useState(false);
  const pageSize = 8;

  const [selectedPurchase, setSelectedPurchase] = useState(null);
  const [settlingTarget, setSettlingTarget] = useState(null);
  const [settleForm, setSettleForm] = useState({
    amount: '',
    paymentMode: 'NEFT / RTGS',
    referenceNo: '',
    notes: '',
  });
  const [isSettlingPayment, setIsSettlingPayment] = useState(false);
  const [selectedSale, setSelectedSale] = useState(null);
  const [isLoadingSaleDetail, setIsLoadingSaleDetail] = useState(false);
  const [saleDetailError, setSaleDetailError] = useState('');

  // Accept / Reject confirmation & submission states
  const [acceptingOrder, setAcceptingOrder] = useState(null);
  const [acceptError, setAcceptError] = useState('');
  const [rejectingOrder, setRejectingOrder] = useState(null);
  const [deletingDraft, setDeletingDraft] = useState(null);
  const [rejectReason, setRejectReason] = useState('');
  const [rejectError, setRejectError] = useState('');
  const [processingOrderId, setProcessingOrderId] = useState(null);
  const [updatingFulfilmentStage, setUpdatingFulfilmentStage] = useState(false);
  const actionInFlightRef = useRef(false);
  const activeDetailIdRef = useRef(null);

  const loadIncomingOrdersBySource = useCallback(async (source, silent = false) => {
    const cleanSource = source === 'customer' ? 'customer' : 'vendor';
    const setLoading = cleanSource === 'vendor' ? setIsLoadingVendorOrders : setIsLoadingCustomerOrders;
    const setError = cleanSource === 'vendor' ? setVendorOrdersError : setCustomerOrdersError;
    const setOrders = cleanSource === 'vendor' ? setVendorOrders : setCustomerOrders;

    if (!silent) {
      setLoading(true);
    }
    setError(null);

    try {
      const firstPage = await fetchMiddlemanIncomingOrdersApi(cleanSource, {
        page: 1,
        pageSize: 100,
      });
      let allItems = [...(firstPage.items || [])];

      // Fetch all reported pages so older orders remain available to history filters.
      let nextPage = 2;
      let hasMore = firstPage.hasNextPage;
      while (hasMore) {
        const pageData = await fetchMiddlemanIncomingOrdersApi(cleanSource, {
          page: nextPage,
          pageSize: 100,
        });
        if (pageData.items?.length) {
          allItems = [...allItems, ...pageData.items];
        }
        hasMore = Boolean(pageData.hasNextPage);
        nextPage += 1;
      }

      setOrders(allItems);
    } catch (err) {
      setError(err?.message || `Failed to load incoming ${cleanSource} orders.`);
    } finally {
      if (!silent) {
        setLoading(false);
      }
    }
  }, []);

  useEffect(() => {
    if (activeTab === 'farmer') {
      refreshPurchases?.();
    } else if (activeTab === 'vendor') {
      loadIncomingOrdersBySource('vendor', false);
      refreshVendorSales?.();
    } else {
      loadIncomingOrdersBySource('customer', false);
      refreshCustomerSales?.();
    }
  }, [activeTab, refreshPurchases, refreshVendorSales, refreshCustomerSales, loadIncomingOrdersBySource]);

  // Preload badge counts for the inactive incoming tab cleanly on mount without double-fetching the active tab
  useEffect(() => {
    if (activeTab !== 'vendor') {
      loadIncomingOrdersBySource('vendor', false);
    }
    if (activeTab !== 'customer') {
      loadIncomingOrdersBySource('customer', false);
    }
  }, [loadIncomingOrdersBySource]);

  useEffect(() => {
    if (location.state?.activeTab) {
      setActiveTab(location.state.activeTab);
    }
    if (location.state?.partyFilter) {
      setSearchTerm(location.state.partyFilter);
    }
  }, [location.state]);

  const matchesActiveDateRange = useCallback(
    (dateVal) => {
      if (datePreset === 'All Time') return true;
      if (datePreset === 'Custom Range') {
        return isDateInRange(dateVal, 'custom', customFromDate, customToDate);
      }
      return isDateInRange(dateVal, datePreset);
    },
    [datePreset, customFromDate, customToDate]
  );

  const vendorHistory = useMemo(
    () => combineHistoryOrders(vendorOrders, vendorSales, false),
    [vendorOrders, vendorSales]
  );
  const customerHistory = useMemo(
    () => combineHistoryOrders(customerOrders, customerSales, true),
    [customerOrders, customerSales]
  );

  // Decision counts for the currently active Sales tab (Vendor or Customer)
  const activeOrderDecisionCounts = useMemo(() => {
    const sourceList = activeTab === 'vendor' ? vendorHistory : customerHistory;
    return sourceList.reduce(
      (counts, order) => {
        counts.ALL += 1;
        if (counts[order.orderStatus] !== undefined) counts[order.orderStatus] += 1;
        return counts;
      },
      { ALL: 0, Pending: 0, Accepted: 0, Rejected: 0, Draft: 0 }
    );
  }, [activeTab, vendorHistory, customerHistory]);

  // 1. Filter Farmer Purchases
  const filteredPurchases = useMemo(() => {
    return purchases.filter((p) => {
      const matchSearch =
        !searchTerm ||
        (p.purchaseId && p.purchaseId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (p.farmerName && p.farmerName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (p.cropName && p.cropName.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchCrop = cropFilter === 'ALL' || p.cropName === cropFilter;
      const matchOtp = otpFilter === 'ALL' || p.otpStatus === otpFilter;
      const matchDate = matchesActiveDateRange(p.purchaseDate || p.createdAt);

      return matchSearch && matchCrop && matchOtp && matchDate;
    });
  }, [purchases, searchTerm, cropFilter, otpFilter, matchesActiveDateRange]);

  // 2. Filter Incoming Vendor Orders (source = 'vendor')
  const filteredVendorOrders = useMemo(() => {
    return vendorHistory.filter((s) => {
      const matchSearch =
        !searchTerm ||
        (s.orderCode && s.orderCode.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.saleId && s.saleId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.vendorId && s.vendorId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.vendorName && s.vendorName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.productName && s.productName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.utrNumber && s.utrNumber.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.transactionReference && s.transactionReference.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.mobile && s.mobile.includes(searchTerm));

      const matchCrop =
        cropFilter === 'ALL' ||
        String(s.productName || s.cropName || '').toLowerCase() === cropFilter.toLowerCase();
      const matchOtp =
        otpFilter === 'ALL' ||
        !s.otpStatus ||
        String(s.otpStatus).toLowerCase() === otpFilter.toLowerCase();
      const matchDecision =
        decisionFilter === 'ALL' || s.orderStatus === decisionFilter;
      const matchDate = matchesActiveDateRange(s.orderDate || s.salesDate);

      return matchSearch && matchCrop && matchOtp && matchDecision && matchDate;
    });
  }, [vendorHistory, searchTerm, cropFilter, otpFilter, decisionFilter, matchesActiveDateRange]);

  // 3. Filter Incoming Customer Orders (source = 'customer')
  const filteredCustomerOrders = useMemo(() => {
    return customerHistory.filter((s) => {
      const matchSearch =
        !searchTerm ||
        (s.orderCode && s.orderCode.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.saleId && s.saleId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.customerId && s.customerId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.customerName && s.customerName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.productName && s.productName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.utrNumber && s.utrNumber.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.transactionReference && s.transactionReference.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.mobile && s.mobile.includes(searchTerm));

      const matchCrop =
        cropFilter === 'ALL' ||
        String(s.productName || s.cropName || '').toLowerCase() === cropFilter.toLowerCase();
      const matchOtp =
        otpFilter === 'ALL' ||
        !s.otpStatus ||
        String(s.otpStatus).toLowerCase() === otpFilter.toLowerCase();
      const matchDecision =
        decisionFilter === 'ALL' || s.orderStatus === decisionFilter;
      const matchDate = matchesActiveDateRange(s.orderDate || s.salesDate);

      return matchSearch && matchCrop && matchOtp && matchDecision && matchDate;
    });
  }, [customerHistory, searchTerm, cropFilter, otpFilter, decisionFilter, matchesActiveDateRange]);

  const currentDataset =
    activeTab === 'farmer'
      ? filteredPurchases
      : activeTab === 'vendor'
      ? filteredVendorOrders
      : filteredCustomerOrders;
  const totalItems = currentDataset.length;
  const paginatedData = currentDataset.slice((currentPage - 1) * pageSize, currentPage * pageSize);

  const hasActiveFilters =
    Boolean(searchTerm) ||
    cropFilter !== 'ALL' ||
    otpFilter !== 'ALL' ||
    (activeTab !== 'farmer' && (decisionFilter !== 'ALL' || datePreset !== 'All Time'));

  const handleResetFilters = () => {
    setSearchTerm('');
    setCropFilter('ALL');
    setOtpFilter('ALL');
    setDecisionFilter('ALL');
    setDatePreset('All Time');
    setCustomFromDate('');
    setCustomToDate('');
    setCurrentPage(1);
  };

  const handleManualRefresh = async () => {
    if (isRefreshingTab) return;
    setIsRefreshingTab(true);
    try {
      if (activeTab === 'farmer') {
        await refreshPurchases?.({ force: true });
      } else if (activeTab === 'vendor') {
        await Promise.all([
          loadIncomingOrdersBySource('vendor', false),
          refreshVendorSales?.({ force: true }),
        ]);
      } else {
        await Promise.all([
          loadIncomingOrdersBySource('customer', false),
          refreshCustomerSales?.({ force: true }),
        ]);
      }
    } finally {
      setIsRefreshingTab(false);
    }
  };

  const handleViewPurchaseDetails = async (p) => {
    setSelectedPurchase(p);
    const id = p?.purchaseId || p?.id;
    if (id) {
      const detail = await fetchMiddlemanPurchaseByIdApi(id);
      if (detail) {
        setSelectedPurchase((prev) => (prev ? { ...prev, ...detail } : prev));
      }
    }
  };

  const handleViewIncomingOrderDetails = async (order, source) => {
    const cleanSource = source === 'customer' ? 'customer' : 'vendor';
    const orderIdentifier = order?.orderId ?? order?.orderCode ?? order?.saleId;
    const trackKey = `${cleanSource}:${orderIdentifier}`;
    activeDetailIdRef.current = trackKey;
    setSaleDetailError('');
    setSelectedSale({ ...order, isCustomer: cleanSource === 'customer' });

    if (orderIdentifier !== null && orderIdentifier !== undefined && String(orderIdentifier).trim() !== '') {
      setIsLoadingSaleDetail(true);
      try {
        const detail = order.isLegacySale
          ? cleanSource === 'customer'
            ? await fetchMiddlemanCustomerSaleByIdApi(order.id ?? orderIdentifier)
            : await fetchMiddlemanVendorSaleByIdApi(order.id ?? orderIdentifier)
          : await fetchMiddlemanIncomingOrderByIdApi(cleanSource, orderIdentifier);
        if (detail && activeDetailIdRef.current === trackKey) {
          setSelectedSale((prev) => (prev ? { ...prev, ...detail } : detail));
        }
      } catch (err) {
        if (activeDetailIdRef.current === trackKey) {
          setSaleDetailError(err?.message || 'Unable to load full order details.');
        }
      } finally {
        if (activeDetailIdRef.current === trackKey) {
          setIsLoadingSaleDetail(false);
        }
      }
    }
  };

  // Keep open Order Details modal synchronized with list state
  const liveSelectedSale = useMemo(() => {
    if (!selectedSale) return null;
    const list = selectedSale.isCustomer ? customerOrders : vendorOrders;
    const latestFromList = list.find(
      (item) =>
        (item.orderId != null && selectedSale.orderId != null && item.orderId === selectedSale.orderId) ||
        (item.orderCode && selectedSale.orderCode && item.orderCode === selectedSale.orderCode)
    );
    if (!latestFromList) return selectedSale;
    return {
      ...latestFromList,
      ...selectedSale,
      utrNumber: selectedSale.utrNumber || latestFromList.utrNumber || '',
      transactionReference: selectedSale.transactionReference || latestFromList.transactionReference || '',
      transactionDate: selectedSale.transactionDate || latestFromList.transactionDate || null,
      orderStatus: latestFromList.orderStatus,
      decisionStatus: latestFromList.orderStatus,
      rejectionReason: latestFromList.rejectionReason || selectedSale.rejectionReason,
    };
  }, [selectedSale, customerOrders, vendorOrders]);

  useEffect(() => {
    if (!liveSelectedSale) return undefined;

    const htmlEl = document.documentElement;
    const bodyEl = document.body;
    const scrollX = window.scrollX || window.pageXOffset || htmlEl.scrollLeft || 0;
    const scrollY = window.scrollY || window.pageYOffset || htmlEl.scrollTop || 0;
    const scrollbarWidth = Math.max(0, window.innerWidth - htmlEl.clientWidth);

    const prevHtmlOverflow = htmlEl.style.overflow;
    const prevHtmlOverflowY = htmlEl.style.overflowY;
    const prevHtmlOverflowX = htmlEl.style.overflowX;

    const prevBodyOverflow = bodyEl.style.overflow;
    const prevBodyOverflowY = bodyEl.style.overflowY;
    const prevBodyOverflowX = bodyEl.style.overflowX;
    const prevBodyPaddingRight = bodyEl.style.paddingRight;

    htmlEl.style.overflow = 'hidden';
    htmlEl.style.overflowY = 'hidden';
    htmlEl.style.overflowX = 'hidden';
    bodyEl.style.overflow = 'hidden';
    bodyEl.style.overflowY = 'hidden';
    bodyEl.style.overflowX = 'hidden';

    if (scrollbarWidth > 0) {
      const computedBodyPaddingRight = parseFloat(window.getComputedStyle(bodyEl).paddingRight) || 0;
      bodyEl.style.paddingRight = `${computedBodyPaddingRight + scrollbarWidth}px`;
    }

    window.scrollTo(scrollX, scrollY);

    return () => {
      htmlEl.style.overflow = prevHtmlOverflow;
      htmlEl.style.overflowY = prevHtmlOverflowY;
      htmlEl.style.overflowX = prevHtmlOverflowX;

      bodyEl.style.overflow = prevBodyOverflow;
      bodyEl.style.overflowY = prevBodyOverflowY;
      bodyEl.style.overflowX = prevBodyOverflowX;
      bodyEl.style.paddingRight = prevBodyPaddingRight;

      window.scrollTo(scrollX, scrollY);
    };
  }, [Boolean(liveSelectedSale)]);

  // Open Accept Confirmation Dialog (Pending orders only)
  const handlePromptAcceptOrder = (order) => {
    if (!order || actionInFlightRef.current || processingOrderId) return;
    if (normalizeIncomingOrderStatus(order.orderStatus) !== 'Pending') return;
    setAcceptError('');
    setAcceptingOrder(order);
  };

  // POST /api/v1/middleman/transaction-history/incoming/{source}/{orderId}/accept
  const handleConfirmAcceptOrder = async () => {
    if (!acceptingOrder || actionInFlightRef.current || processingOrderId) return;
    const source = acceptingOrder.isCustomer ? 'customer' : 'vendor';
    const targetOrderId = acceptingOrder.orderId ?? acceptingOrder.orderCode ?? acceptingOrder.saleId;
    if (targetOrderId === null || targetOrderId === undefined || String(targetOrderId).trim() === '') {
      setAcceptError('Unable to determine order ID for acceptance.');
      return;
    }

    actionInFlightRef.current = true;
    setProcessingOrderId(acceptingOrder.saleId || String(targetOrderId));
    setAcceptError('');
    try {
      const result = await acceptMiddlemanIncomingOrderApi(source, targetOrderId);
      const updatedOrder = result?.order;

      const setList = source === 'customer' ? setCustomerOrders : setVendorOrders;
      if (updatedOrder) {
        setList((prev) =>
          prev.map((item) =>
            (item.orderId != null && item.orderId === updatedOrder.orderId) ||
            (item.orderCode && item.orderCode === updatedOrder.orderCode)
              ? { ...item, ...updatedOrder }
              : item
          )
        );
      }

      if (
        selectedSale &&
        ((selectedSale.orderId != null && selectedSale.orderId === acceptingOrder.orderId) ||
          selectedSale.saleId === acceptingOrder.saleId)
      ) {
        setSelectedSale((prev) =>
          prev ? { ...prev, ...(updatedOrder || {}), orderStatus: updatedOrder?.orderStatus || 'Accepted', decisionStatus: updatedOrder?.orderStatus || 'Accepted' } : null
        );
      }

      toast.success(result?.message || `Order ${acceptingOrder.orderCode || acceptingOrder.saleId} accepted.`);
      setAcceptingOrder(null);
      await loadIncomingOrdersBySource(source, true);
      await Promise.allSettled([
        refreshInventory?.({ force: true }),
        refreshLedger?.({ force: true }),
      ]);
      setCentralRefreshKey((k) => k + 1);
    } catch (err) {
      const errMsg = err?.message || 'Unable to accept incoming order. Please try again.';
      setAcceptError(errMsg);
      toast.error(errMsg);
    } finally {
      actionInFlightRef.current = false;
      setProcessingOrderId(null);
    }
  };

  // Open Reject Order Modal (Pending orders only)
  const handlePromptRejectOrder = (order) => {
    if (!order || actionInFlightRef.current || processingOrderId) return;
    if (normalizeIncomingOrderStatus(order.orderStatus) !== 'Pending') return;
    setRejectReason('');
    setRejectError('');
    setRejectingOrder(order);
  };

  // POST /api/v1/middleman/transaction-history/incoming/{source}/{orderId}/reject
  const handleConfirmRejectOrder = async (e) => {
    e.preventDefault();
    if (!rejectingOrder || actionInFlightRef.current || processingOrderId) return;

    const trimmedReason = rejectReason.trim();
    if (!trimmedReason) {
      setRejectError('Rejection reason is required.');
      return;
    }
    if (trimmedReason.length < MIN_REJECTION_REASON_LENGTH) {
      setRejectError(`Rejection reason must be at least ${MIN_REJECTION_REASON_LENGTH} characters.`);
      return;
    }
    if (trimmedReason.length > MAX_REJECTION_REASON_LENGTH) {
      setRejectError(`Rejection reason cannot exceed ${MAX_REJECTION_REASON_LENGTH} characters.`);
      return;
    }

    const source = rejectingOrder.isCustomer ? 'customer' : 'vendor';
    const targetOrderId = rejectingOrder.orderId ?? rejectingOrder.orderCode ?? rejectingOrder.saleId;
    if (targetOrderId === null || targetOrderId === undefined || String(targetOrderId).trim() === '') {
      setRejectError('Unable to determine order ID for rejection.');
      return;
    }

    actionInFlightRef.current = true;
    setProcessingOrderId(rejectingOrder.saleId || String(targetOrderId));
    setRejectError('');
    try {
      const result = await rejectMiddlemanIncomingOrderApi(source, targetOrderId, trimmedReason);
      const updatedOrder = result?.order;

      const setList = source === 'customer' ? setCustomerOrders : setVendorOrders;
      if (updatedOrder) {
        setList((prev) =>
          prev.map((item) =>
            (item.orderId != null && item.orderId === updatedOrder.orderId) ||
            (item.orderCode && item.orderCode === updatedOrder.orderCode)
              ? { ...item, ...updatedOrder }
              : item
          )
        );
      }

      if (
        selectedSale &&
        ((selectedSale.orderId != null && selectedSale.orderId === rejectingOrder.orderId) ||
          selectedSale.saleId === rejectingOrder.saleId)
      ) {
        setSelectedSale((prev) =>
          prev
            ? {
                ...prev,
                ...(updatedOrder || {}),
                orderStatus: updatedOrder?.orderStatus || 'Rejected',
                decisionStatus: updatedOrder?.orderStatus || 'Rejected',
                rejectionReason: updatedOrder?.rejectionReason || trimmedReason,
              }
            : null
        );
      }

      toast.success(result?.message || `Order ${rejectingOrder.orderCode || rejectingOrder.saleId} rejected.`);
      setRejectingOrder(null);
      setRejectReason('');
      await loadIncomingOrdersBySource(source, true);
      await Promise.allSettled([
        refreshInventory?.({ force: true }),
        refreshLedger?.({ force: true }),
      ]);
      setCentralRefreshKey((k) => k + 1);
    } catch (err) {
      const errMsg = err?.message || 'Unable to reject incoming order. Please try again.';
      setRejectError(errMsg);
      toast.error(errMsg);
    } finally {
      actionInFlightRef.current = false;
      setProcessingOrderId(null);
    }
  };

  // Sync modal + customer orders list immediately after Middleman verifies or rejects a customer UTR payment
  const handleCustomerPaymentUpdated = useCallback(
    async (paymentResult) => {
      if (paymentResult) {
        const nextStatus = paymentResult.paymentStatus;
        const nextPaid =
          paymentResult.verifiedPaidAmount !== undefined && paymentResult.verifiedPaidAmount !== null
            ? Number(paymentResult.verifiedPaidAmount)
            : undefined;
        const nextDue =
          paymentResult.remainingBalance !== undefined && paymentResult.remainingBalance !== null
            ? Number(paymentResult.remainingBalance)
            : undefined;

        setSelectedSale((prev) => {
          if (!prev) return prev;
          return {
            ...prev,
            ...(nextStatus ? { paymentStatus: nextStatus } : {}),
            ...(nextPaid !== undefined ? { paidAmount: nextPaid } : {}),
            ...(nextDue !== undefined ? { dueAmount: nextDue, outstandingAmount: nextDue } : {}),
          };
        });
      }

      await loadIncomingOrdersBySource('customer', true);
      await Promise.allSettled([refreshLedger?.({ force: true })]);
      setCentralRefreshKey((k) => k + 1);
    },
    [loadIncomingOrdersBySource, refreshLedger]
  );

  const handleVendorPaymentUpdated = useCallback(
    async (paymentResult) => {
      if (paymentResult) {
        const nextStatus = paymentResult.paymentStatus;
        const nextPaid =
          paymentResult.verifiedPaidAmount !== undefined && paymentResult.verifiedPaidAmount !== null
            ? Number(paymentResult.verifiedPaidAmount)
            : undefined;
        const nextDue =
          paymentResult.remainingBalance !== undefined && paymentResult.remainingBalance !== null
            ? Number(paymentResult.remainingBalance)
            : undefined;

        setSelectedSale((prev) => {
          if (!prev) return prev;
          return {
            ...prev,
            ...(nextStatus ? { paymentStatus: nextStatus } : {}),
            ...(nextPaid !== undefined ? { paidAmount: nextPaid } : {}),
            ...(nextDue !== undefined ? { dueAmount: nextDue, outstandingAmount: nextDue } : {}),
          };
        });
      }

      await loadIncomingOrdersBySource('vendor', true);
      await Promise.allSettled([refreshLedger?.({ force: true })]);
      setCentralRefreshKey((k) => k + 1);
    },
    [loadIncomingOrdersBySource, refreshLedger]
  );

  const handleAdvanceOrderFulfilment = useCallback(
    async (order, nextStage) => {
      if (!order || !nextStage || updatingFulfilmentStage) return;
      const targetId = order.orderCode || order.orderId || order.saleId;
      if (!targetId) return;
      const source = order.isCustomer ? 'customer' : 'vendor';
      setUpdatingFulfilmentStage(true);
      try {
        const res = await updateMiddlemanIncomingFulfilmentStatusApi(source, targetId, nextStage);
        if (res?.order) {
          setSelectedSale((prev) => (prev ? { ...prev, ...res.order } : res.order));
        }
        toast.success(res?.message || `Order marked as ${nextStage}.`);
        await loadIncomingOrdersBySource(source, true);
      } catch (err) {
        toast.error(err?.message || `Unable to mark order as ${nextStage}.`);
      } finally {
        setUpdatingFulfilmentStage(false);
      }
    },
    [updatingFulfilmentStage, loadIncomingOrdersBySource]
  );

  const handleOrderDispatchUpdated = useCallback(async () => {
    if (!selectedSale || selectedSale?.isLegacySale) return;
    const targetId = selectedSale.orderCode || selectedSale.orderId || selectedSale.saleId;
    if (!targetId) return;
    const source = selectedSale.isCustomer ? 'customer' : 'vendor';
    try {
      const refreshed = await fetchMiddlemanIncomingOrderByIdApi(source, targetId);
      if (refreshed) {
        setSelectedSale((prev) => (prev ? { ...prev, ...refreshed } : refreshed));
      }
      await loadIncomingOrdersBySource(source, true);
    } catch {
      // Non-blocking refresh
    }
  }, [selectedSale, loadIncomingOrdersBySource]);

  const activeIncomingError =
    activeTab === 'vendor'
      ? vendorOrdersError
      : activeTab === 'customer'
      ? customerOrdersError
      : null;

  return (
    <div className="space-y-5">
      <MiddlemanPageHeader
        title="Sales Order History"
        subtitle="Auditable records of farmer produce procurement, incoming vendor orders, and incoming customer orders."
        actions={
          <div className="flex flex-wrap items-center gap-2">
            <button
              type="button"
              onClick={handleManualRefresh}
              disabled={isRefreshingTab}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold bg-[#CCFBF1]/70 text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white disabled:opacity-50 transition-colors cursor-pointer"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${isRefreshingTab ? 'animate-spin' : ''}`} />
              <span>Refresh</span>
            </button>
            <button
              type="button"
              onClick={() => navigate('/middleman/purchases')}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] shadow-xs cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5" />
              <span>New Purchase</span>
            </button>
            <button
              type="button"
              onClick={() => navigate('/middleman/sales/vendors')}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white hover:bg-slate-50 text-[#1F2937] shadow-2xs cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5 text-[#0F766E]" />
              <span>Vendor Sale</span>
            </button>
            <button
              type="button"
              onClick={() => navigate('/middleman/sales/customers')}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white hover:bg-slate-50 text-[#1F2937] shadow-2xs cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5 text-[#0F766E]" />
              <span>Customer Sale</span>
            </button>
          </div>
        }
      />

      {/* Primary Section Selector: 1. Farmer Purchase History, 2. Sales to Vendors, 3. Sales to Customers */}
      <div className="flex flex-wrap items-center border-b border-[#E2E8F0] gap-3">
        <button
          type="button"
          onClick={() => {
            setActiveTab('farmer');
            setCurrentPage(1);
          }}
          className={`flex items-center gap-2 pb-3 px-3 text-sm font-bold border-b-2 transition-all cursor-pointer ${
            activeTab === 'farmer'
              ? 'border-[#0F766E] text-[#0F766E]'
              : 'border-transparent text-[#64748B] hover:text-[#1F2937]'
          }`}
        >
          <ShoppingCart className="w-4 h-4" />
          <span>Farmer Purchase History</span>
          <span className="px-2 py-0.5 text-xs rounded-full bg-slate-100 text-[#64748B]">
            {purchases.length}
          </span>
        </button>

        <button
          type="button"
          onClick={() => {
            setActiveTab('vendor');
            setCurrentPage(1);
          }}
          className={`flex items-center gap-2 pb-3 px-3 text-sm font-bold border-b-2 transition-all cursor-pointer ${
            activeTab === 'vendor'
              ? 'border-[#0F766E] text-[#0F766E]'
              : 'border-transparent text-[#64748B] hover:text-[#1F2937]'
          }`}
        >
          <Building2 className="w-4 h-4" />
          <span>Sales to Vendors</span>
          <span className="px-2 py-0.5 text-xs rounded-full bg-slate-100 text-[#64748B]">
            {vendorHistory.length}
          </span>
        </button>

        <button
          type="button"
          onClick={() => {
            setActiveTab('customer');
            setCurrentPage(1);
          }}
          className={`flex items-center gap-2 pb-3 px-3 text-sm font-bold border-b-2 transition-all cursor-pointer ${
            activeTab === 'customer'
              ? 'border-[#0F766E] text-[#0F766E]'
              : 'border-transparent text-[#64748B] hover:text-[#1F2937]'
          }`}
        >
          <Store className="w-4 h-4" />
          <span>Sales to Customers</span>
          <span className="px-2 py-0.5 text-xs rounded-full bg-slate-100 text-[#64748B]">
            {customerHistory.length}
          </span>
        </button>

        <button
          type="button"
          onClick={() => {
            setActiveTab('centralized');
            setCurrentPage(1);
          }}
          className={`flex items-center gap-2 pb-3 px-3 text-sm font-bold border-b-2 transition-all cursor-pointer ${
            activeTab === 'centralized'
              ? 'border-[#0F766E] text-[#0F766E]'
              : 'border-transparent text-[#64748B] hover:text-[#1F2937]'
          }`}
        >
          <span>Centralized All-Portal Sync (In &amp; Out)</span>
        </button>
      </div>

      {activeTab === 'centralized' ? (
        <div className="bg-white border border-[#E2E8F0] rounded-2xl p-4 shadow-2xs">
          <CentralizedTransactionsPanel
            portal="Middleman"
            refreshTrigger={centralRefreshKey}
            onAcceptOrder={(row) =>
              handlePromptAcceptOrder({
                ...row,
                isCustomer: row.sourceType === 'CustomerMiddlemanOrder' || row.senderRole === 'Customer',
                orderId: row.transactionId,
                orderCode: row.transactionId,
                saleId: row.transactionId,
                orderStatus: row.transactionStatus,
                businessName: row.senderName,
                vendorName: row.senderName,
                cropName: row.productName,
              })
            }
            onRejectOrder={(row) =>
              handlePromptRejectOrder({
                ...row,
                isCustomer: row.sourceType === 'CustomerMiddlemanOrder' || row.senderRole === 'Customer',
                orderId: row.transactionId,
                orderCode: row.transactionId,
                saleId: row.transactionId,
                orderStatus: row.transactionStatus,
                businessName: row.senderName,
                vendorName: row.senderName,
                cropName: row.productName,
              })
            }
          />
        </div>
      ) : (
        <>
      {/* Incoming Orders Status Filter Pills (Displayed exclusively on Sales to Vendors & Sales to Customers) */}
      {activeTab !== 'farmer' && (
        <div className="bg-white border border-[#E2E8F0] rounded-xl p-2 flex flex-wrap items-center justify-between gap-2 shadow-2xs">
          <div className="flex flex-wrap items-center gap-1.5">
            {ORDER_DECISION_FILTERS.map((statusOption) => {
              const isActive = decisionFilter === statusOption;
              const label = statusOption === 'ALL' ? 'All Orders' : statusOption;
              const count = activeOrderDecisionCounts[statusOption] ?? 0;
              return (
                <button
                  key={statusOption}
                  type="button"
                  onClick={() => {
                    setDecisionFilter(statusOption);
                    setCurrentPage(1);
                  }}
                  className={`inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-bold transition-colors cursor-pointer ${
                    isActive
                      ? 'bg-[#0F766E] text-white shadow-2xs'
                      : 'text-[#64748B] hover:bg-[#CCFBF1]/45 hover:text-[#0F766E]'
                  }`}
                >
                  <span>{label}</span>
                  <span
                    className={`px-1.5 py-0.5 rounded-full text-[10px] font-bold ${
                      isActive ? 'bg-white/20 text-white' : 'bg-slate-100 text-[#1F2937]'
                    }`}
                  >
                    {count}
                  </span>
                </button>
              );
            })}
          </div>

          <span className="text-[11px] font-medium text-[#64748B] px-2">
            Source:{' '}
            <strong className="text-[#0F766E]">
              {activeTab === 'vendor' ? 'Vendor Orders Only' : 'Customer Orders Only'}
            </strong>
          </span>
        </div>
      )}

      {/* Search & Filter Bar */}
      <div className="flex flex-col gap-3 bg-white p-4 rounded-xl border border-[#E2E8F0] shadow-2xs">
        <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-3">
          <SearchInput
            value={searchTerm}
            onChange={(val) => {
              setSearchTerm(val);
              setCurrentPage(1);
            }}
            placeholder={
              activeTab === 'farmer'
                ? 'Search by Purchase ID, Farmer Name, Crop...'
                : activeTab === 'vendor'
                ? 'Search by Order ID, Vendor Name, Product...'
                : 'Search by Order ID, Customer Name, Product...'
            }
            className="w-full lg:max-w-xs"
          />

          <div className="flex flex-wrap items-center gap-2.5">
            {activeTab !== 'farmer' && (
              <div className="relative inline-flex items-center">
                <Calendar className="w-3.5 h-3.5 text-[#0F766E] absolute left-3 pointer-events-none" />
                <select
                  value={datePreset}
                  onChange={(e) => {
                    setDatePreset(e.target.value);
                    setCurrentPage(1);
                  }}
                  aria-label="Filter by date range"
                  className="pl-8 pr-7 py-2 text-xs bg-white rounded-xl border border-[#E2E8F0] text-[#1F2937] font-medium hover:border-[#CBD5E1] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none cursor-pointer transition-all"
                >
                  {DATE_RANGE_PRESETS.map((preset) => (
                    <option key={preset} value={preset}>
                      Date: {preset}
                    </option>
                  ))}
                </select>
              </div>
            )}

            <FilterDropdown
              label="Crop"
              value={cropFilter}
              onChange={(val) => {
                setCropFilter(val);
                setCurrentPage(1);
              }}
              options={CROP_LIST}
            />

            <FilterDropdown
              label="OTP Status"
              value={otpFilter}
              onChange={(val) => {
                setOtpFilter(val);
                setCurrentPage(1);
              }}
              options={['Confirmed', 'Verified', 'Not Required', 'Pending', 'Draft', 'Rejected', 'Cancelled', 'Expired']}
            />

            {hasActiveFilters && (
              <button
                type="button"
                onClick={handleResetFilters}
                className="inline-flex items-center gap-1 px-2.5 py-2 rounded-xl text-xs font-semibold text-[#0F766E] hover:bg-[#CCFBF1]/50 transition-colors cursor-pointer"
              >
                <RotateCcw className="w-3.5 h-3.5" />
                <span>Reset</span>
              </button>
            )}
          </div>
        </div>

        {/* Custom Date Range Pickers */}
        {activeTab !== 'farmer' && datePreset === 'Custom Range' && (
          <div className="flex flex-wrap items-center gap-3 pt-2.5 border-t border-[#E2E8F0] text-xs">
            <span className="font-semibold text-[#64748B]">Custom Order Date Range:</span>
            <label className="inline-flex items-center gap-1.5">
              <span className="text-[#64748B]">From</span>
              <input
                type="date"
                value={customFromDate}
                onChange={(e) => {
                  setCustomFromDate(e.target.value);
                  setCurrentPage(1);
                }}
                className="px-2.5 py-1.5 rounded-lg border border-[#E2E8F0] text-xs text-[#1F2937] focus:outline-none focus:border-[#0F766E]"
              />
            </label>
            <label className="inline-flex items-center gap-1.5">
              <span className="text-[#64748B]">To</span>
              <input
                type="date"
                value={customToDate}
                onChange={(e) => {
                  setCustomToDate(e.target.value);
                  setCurrentPage(1);
                }}
                className="px-2.5 py-1.5 rounded-lg border border-[#E2E8F0] text-xs text-[#1F2937] focus:outline-none focus:border-[#0F766E]"
              />
            </label>
          </div>
        )}
      </div>

      {/* API Error Banner with Retry (for Incoming Vendor / Customer Orders) */}
      {activeIncomingError && (
        <div className="p-3.5 rounded-xl bg-rose-50 border border-rose-200 flex flex-wrap items-center justify-between gap-3 text-xs text-rose-800">
          <div className="flex items-center gap-2 font-semibold">
            <AlertTriangle className="w-4 h-4 text-rose-600 shrink-0" />
            <span>{activeIncomingError}</span>
          </div>
          <button
            type="button"
            onClick={() =>
              loadIncomingOrdersBySource(activeTab === 'customer' ? 'customer' : 'vendor', false)
            }
            className="px-3 py-1.5 rounded-lg font-bold bg-white border border-rose-200 text-rose-700 hover:bg-rose-600 hover:text-white transition-colors cursor-pointer"
          >
            Retry
          </button>
        </div>
      )}

      {/* Selected Section Table */}
      <SectionCard bodyClassName="p-0">
        {activeTab === 'farmer' ? (
          <PurchaseHistoryTable
            purchases={paginatedData}
            loading={Boolean(loadingStates?.purchases) && purchases.length === 0}
            onViewDetails={handleViewPurchaseDetails}
            onEditDraft={(p) => navigate('/middleman/purchases', { state: { draftPurchase: p } })}
            onDeleteDraft={(p) => setDeletingDraft({ type: 'purchase', item: p, label: p.purchaseId })}
          />
        ) : activeTab === 'vendor' ? (
          <div className="space-y-3">
            <div className="flex flex-wrap items-center gap-2 px-4 pt-3 border-b border-[#E2E8F0] pb-3">
              <button
                type="button"
                onClick={() => setVendorSubView('orders')}
                className={`px-3.5 py-1.5 rounded-lg text-xs font-semibold transition-all cursor-pointer ${
                  vendorSubView === 'orders'
                    ? 'bg-[#0F766E] text-white'
                    : 'bg-slate-50 text-[#475569] border border-[#E2E8F0] hover:bg-slate-100'
                }`}
              >
                Incoming &amp; Vendor Orders
              </button>
              <button
                type="button"
                onClick={() => setVendorSubView('centralized')}
                className={`px-3.5 py-1.5 rounded-lg text-xs font-semibold transition-all cursor-pointer ${
                  vendorSubView === 'centralized'
                    ? 'bg-[#0F766E] text-white'
                    : 'bg-slate-50 text-[#475569] border border-[#E2E8F0] hover:bg-slate-100'
                }`}
              >
                Centralized Sync View (In &amp; Out)
              </button>
            </div>
            {vendorSubView === 'centralized' ? (
              <div className="p-4">
                <CentralizedTransactionsPanel
                  portal="Middleman"
                  refreshTrigger={centralRefreshKey}
                  onAcceptOrder={(row) =>
                    handlePromptAcceptOrder({
                      ...row,
                      isCustomer: String(row?.senderRole || '').toLowerCase() === 'customer',
                      orderId: row.transactionId,
                      orderCode: row.transactionId,
                      saleId: row.transactionId,
                      orderStatus: row.transactionStatus,
                      businessName: row.senderName,
                      vendorName: row.senderName,
                      cropName: row.productName,
                    })
                  }
                  onRejectOrder={(row) =>
                    handlePromptRejectOrder({
                      ...row,
                      isCustomer: String(row?.senderRole || '').toLowerCase() === 'customer',
                      orderId: row.transactionId,
                      orderCode: row.transactionId,
                      saleId: row.transactionId,
                      orderStatus: row.transactionStatus,
                      businessName: row.senderName,
                      vendorName: row.senderName,
                      cropName: row.productName,
                    })
                  }
                />
              </div>
            ) : (
              <VendorSalesTable
                sales={paginatedData}
                loading={(isLoadingVendorOrders || loadingStates?.vendorSales) && vendorHistory.length === 0}
                onViewDetails={(row) => handleViewIncomingOrderDetails(row, 'vendor')}
                onAcceptOrder={handlePromptAcceptOrder}
                onRejectOrder={handlePromptRejectOrder}
                onEditDraft={(s) => navigate('/middleman/sales/vendors', { state: { draftVendorSale: s } })}
                onDeleteDraft={(s) => setDeletingDraft({ type: 'vendor', item: s, label: s.saleId })}
                processingOrderId={processingOrderId}
              />
            )}
          </div>
        ) : (
          <CustomerSalesTable
            sales={paginatedData}
            loading={(isLoadingCustomerOrders || loadingStates?.customerSales) && customerHistory.length === 0}
            onViewDetails={(row) => handleViewIncomingOrderDetails(row, 'customer')}
            onAcceptOrder={handlePromptAcceptOrder}
            onRejectOrder={handlePromptRejectOrder}
            onEditDraft={(s) => navigate('/middleman/sales/customers', { state: { draftCustomerSale: s } })}
            onDeleteDraft={(s) => setDeletingDraft({ type: 'customer', item: s, label: s.saleId })}
            processingOrderId={processingOrderId}
          />
        )}

        {(activeTab !== 'vendor' || vendorSubView !== 'centralized') && (
          <Pagination
            currentPage={currentPage}
            totalItems={totalItems}
            pageSize={pageSize}
            onPageChange={setCurrentPage}
          />
        )}
      </SectionCard>
        </>
      )}

      {/* Complete Purchase Detail Modal (Tab 1) */}
      {selectedPurchase && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
          <div className="w-full max-w-2xl bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-6 space-y-4 max-h-[90vh] overflow-y-auto">
            {(() => {
              const pStatus = String(selectedPurchase.status || '').trim().toLowerCase();
              const pOtpStatus = String(selectedPurchase.otpStatus || '').trim().toLowerCase();
              const isPurchaseCancelledOrRejected =
                pStatus === 'rejected' ||
                pStatus === 'cancelled' ||
                pOtpStatus === 'rejected' ||
                pOtpStatus === 'cancelled';

              const farmerPayable = Number(
                selectedPurchase.farmerPayableAmount ??
                  selectedPurchase.subtotal ??
                  Number(selectedPurchase.quantity) * Number(selectedPurchase.rate)
              ) || 0;
              const logisticsTotal = Number(
                selectedPurchase.totalLogisticsExpenses ??
                  selectedPurchase.additionalCharges ??
                  (Number(selectedPurchase.transportation) || 0) +
                    (Number(selectedPurchase.loading) || 0) +
                    (Number(selectedPurchase.otherCharges) || 0)
              ) || 0;
              const total = Number(selectedPurchase.totalLandedCost ?? selectedPurchase.totalAmount) || (farmerPayable + logisticsTotal);
              const paid = Number(selectedPurchase.paidAmount) || 0;
              const due = isPurchaseCancelledOrRejected
                ? 0
                : selectedPurchase.outstandingAmount !== undefined &&
                  selectedPurchase.outstandingAmount !== null
                  ? Number(selectedPurchase.outstandingAmount)
                  : Math.max(0, farmerPayable - paid);
              const payStatus = isPurchaseCancelledOrRejected
                ? 'Cancelled'
                : selectedPurchase.farmerPayment?.paymentStatus ||
                  selectedPurchase.paymentStatus ||
                  calculatePaymentStatus(farmerPayable, paid, due);
              const logisticsItems = Array.isArray(selectedPurchase.logisticsPayments)
                ? selectedPurchase.logisticsPayments
                : [];
              const logisticsPaid = Number(selectedPurchase.logisticsPaidAmount) || 0;
              const logisticsDue = isPurchaseCancelledOrRejected
                ? 0
                : Number(selectedPurchase.logisticsOutstandingAmount) || 0;
              const logisticsStatus =
                logisticsTotal <= 0
                  ? 'No Expenses'
                  : isPurchaseCancelledOrRejected
                    ? 'Cancelled'
                    : selectedPurchase.logisticsPaymentStatus || 'Unpaid';
              const farmerPaymentInfo = selectedPurchase.farmerPayment;
              const history = selectedPurchase.paymentHistory || [];

              const openSettleDialog = ({ ledgerId, label, partyName, maxAmount, defaultMode }) => {
                setSettlingTarget({ ledgerId, label, partyName, maxAmount });
                setSettleForm({
                  amount: String(maxAmount),
                  paymentMode: defaultMode || 'NEFT / RTGS',
                  referenceNo: '',
                  notes: `${label} – ${partyName}`,
                });
              };

              const handleSubmitQuickSettle = async (e) => {
                e.preventDefault();
                if (!settlingTarget?.ledgerId || isSettlingPayment) return;
                const amt = Number(settleForm.amount);
                if (!amt || amt <= 0) {
                  toast.error('Payment amount must be greater than zero.');
                  return;
                }
                if (amt > settlingTarget.maxAmount + 0.01) {
                  toast.error(`Amount cannot exceed due balance (${formatINR(settlingTarget.maxAmount)}).`);
                  return;
                }
                setIsSettlingPayment(true);
                try {
                  await settleLedgerEntry(settlingTarget.ledgerId, amt, {
                    id: settlingTarget.ledgerId,
                    paymentMode: settleForm.paymentMode,
                    referenceNo: settleForm.referenceNo || undefined,
                    notes: settleForm.notes || settlingTarget.label,
                  });
                  const refreshed = await fetchMiddlemanPurchaseByIdApi(selectedPurchase.purchaseId || selectedPurchase.id);
                  if (refreshed) {
                    setSelectedPurchase(refreshed);
                  }
                  await refreshPurchases?.({ force: true });
                  setSettlingTarget(null);
                  toast.success(`${settlingTarget.label} recorded successfully.`);
                } catch (err) {
                  toast.error(err?.response?.data?.message || err?.message || 'Unable to record payment.');
                } finally {
                  setIsSettlingPayment(false);
                }
              };

              return (
                <>
                  <div className="flex items-center justify-between pb-3 border-b border-[#E2E8F0]">
                    <div>
                      <div className="flex items-center gap-2 flex-wrap">
                        <h3 className="text-base sm:text-lg font-bold text-[#1F2937]">
                          Purchase Record &bull;{' '}
                          <span className="font-mono text-[#0F766E]">
                            {selectedPurchase.purchaseId}
                          </span>
                        </h3>
                        <StatusBadge status={selectedPurchase.otpStatus} size="sm" />
                        <span
                          className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(
                            payStatus
                          )}`}
                        >
                          Farmer: {payStatus}
                        </span>
                        {logisticsTotal > 0 && (
                          <span
                            className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(
                              logisticsStatus
                            )}`}
                          >
                            Logistics: {logisticsStatus}
                          </span>
                        )}
                      </div>
                      <p className="text-xs text-[#64748B]">
                        Procured on {formatDate(selectedPurchase.purchaseDate)}
                      </p>
                    </div>

                    <button
                      type="button"
                      onClick={() => {
                        setSettlingTarget(null);
                        setSelectedPurchase(null);
                      }}
                      className="text-[#94A3B8] hover:text-[#1F2937] cursor-pointer"
                    >
                      <X className="w-5 h-5" />
                    </button>
                  </div>

                  {/* Separated Farmer Cost Overview (Historical Logistics only if present) */}
                  <div className={`grid grid-cols-1 ${logisticsTotal > 0 ? 'sm:grid-cols-3' : 'sm:grid-cols-2'} gap-2.5`}>
                    <div className="p-3 bg-emerald-50/60 rounded-xl border border-emerald-200/80">
                      <span className="text-[11px] text-emerald-800 block">Farmer Payable (Product Subtotal)</span>
                      <span className="text-base font-black text-emerald-700">
                        {formatINR(farmerPayable)}
                      </span>
                      <span className="block text-[10px] text-emerald-700 mt-0.5">
                        Paid: {formatINR(paid)} &bull; Due: {formatINR(due)}
                      </span>
                    </div>
                    {logisticsTotal > 0 && (
                      <div className="p-3 bg-amber-50/60 rounded-xl border border-amber-200/80">
                        <span className="text-[11px] text-amber-800 block">Historical Logistics Expenses</span>
                        <span className="text-base font-black text-amber-700">
                          {formatINR(logisticsTotal)}
                        </span>
                        <span className="block text-[10px] text-amber-700 mt-0.5">
                          Paid: {formatINR(logisticsPaid)} &bull; Due: {formatINR(logisticsDue)}
                        </span>
                      </div>
                    )}
                    <div className="p-3 bg-teal-50/60 rounded-xl border border-teal-200/80">
                      <span className="text-[11px] text-[#0F766E] block">
                        {logisticsTotal > 0 ? 'Total Historical Landed Cost' : 'Inventory Purchase Value'}
                      </span>
                      <span className="text-base font-black text-[#0F766E]">
                        {formatINR(total)}
                      </span>
                      <span className="block text-[10px] text-[#64748B] mt-0.5">
                        Rate: {formatINR(selectedPurchase.averageCostPerUnit ?? (selectedPurchase.quantity > 0 ? total / selectedPurchase.quantity : selectedPurchase.rate), true)} / {selectedPurchase.unit || 'Quintal'}
                      </span>
                    </div>
                  </div>

                  {/* Separate Farmer Payment vs Logistics Payment Allocations */}
                  <div className="grid grid-cols-1 gap-3 text-xs">
                    {/* Farmer Payment Card */}
                    <div className="p-3.5 rounded-xl border border-emerald-200/80 bg-emerald-50/30 space-y-2">
                      <div className="flex items-center justify-between gap-2">
                        <div>
                          <span className="text-[10px] font-bold uppercase tracking-wider text-emerald-800 block">
                            Farmer Payment Allocation
                          </span>
                          <span className="font-bold text-[#1F2937]">
                            {selectedPurchase.farmerName || 'Farmer'} &bull; Txn {selectedPurchase.purchaseId}
                          </span>
                        </div>
                        <div className="flex items-center gap-2">
                          <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                            {payStatus}
                          </span>
                          {!isPurchaseCancelledOrRejected &&
                            selectedPurchase.status !== 'Draft' &&
                            due > 0.001 &&
                            farmerPaymentInfo?.ledgerId && (
                              <button
                                type="button"
                                onClick={() =>
                                  openSettleDialog({
                                    ledgerId: farmerPaymentInfo.ledgerId,
                                    label: 'Farmer Payment',
                                    partyName: selectedPurchase.farmerName || 'Farmer',
                                    maxAmount: due,
                                    defaultMode: farmerPaymentInfo.paymentMode || 'NEFT / RTGS',
                                  })
                                }
                                className="px-2.5 py-1 rounded-lg bg-[#0F766E] text-white text-[11px] font-semibold hover:bg-[#115E59] cursor-pointer"
                              >
                                Record Payment
                              </button>
                            )}
                        </div>
                      </div>
                      <div className="grid grid-cols-2 sm:grid-cols-4 gap-2 text-[11px] text-[#64748B]">
                        <div>
                          <span className="block">Product Amount</span>
                          <span className="font-bold text-[#1F2937]">{formatINR(farmerPayable)}</span>
                        </div>
                        <div>
                          <span className="block">Paid / Due</span>
                          <span className="font-semibold text-emerald-700">{formatINR(paid)}</span> /{' '}
                          <span className="font-semibold text-amber-700">{formatINR(due)}</span>
                        </div>
                        <div>
                          <span className="block">Payment Date</span>
                          <span className="font-medium text-[#1F2937]">
                            {farmerPaymentInfo?.paymentDate
                              ? formatDate(farmerPaymentInfo.paymentDate)
                              : formatDate(selectedPurchase.expectedPaymentDate)}
                          </span>
                        </div>
                        <div>
                          <span className="block">Payment Mode</span>
                          <span className="font-medium text-[#1F2937]">
                            {farmerPaymentInfo?.paymentMode || 'Bank Transfer (NEFT/RTGS)'}
                          </span>
                        </div>
                      </div>
                    </div>

                    {/* Logistics Payments Card */}
                    {logisticsItems.length > 0 && (
                      <div className="p-3.5 rounded-xl border border-amber-200/80 bg-amber-50/30 space-y-2">
                        <div className="flex items-center justify-between gap-2">
                          <span className="text-[10px] font-bold uppercase tracking-wider text-amber-800 block">
                            Logistics &amp; Service Provider Payments ({logisticsItems.length})
                          </span>
                          <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(logisticsStatus)}`}>
                            {logisticsStatus}
                          </span>
                        </div>
                        <div className="space-y-2">
                          {logisticsItems.map((item, idx) => (
                            <div
                              key={item.ledgerId || `${item.expenseType}-${idx}`}
                              className="p-2.5 rounded-lg bg-white border border-amber-100 flex flex-col sm:flex-row sm:items-center justify-between gap-2"
                            >
                              <div className="space-y-0.5">
                                <div className="font-bold text-[#1F2937]">
                                  {item.recipientName || 'Pending Transporter Assignment'}
                                </div>
                                <div className="text-[11px] text-[#64748B]">
                                  {item.expenseType} &bull; Mode: {item.paymentMode || 'Cash'} &bull;{' '}
                                  {item.paymentDate ? `Date: ${formatDate(item.paymentDate)}` : 'Scheduled'}
                                </div>
                              </div>
                              <div className="flex items-center gap-2.5">
                                <div className="text-right">
                                  <div className="font-bold text-[#1F2937]">{formatINR(item.expenseAmount)}</div>
                                  {!isPurchaseCancelledOrRejected && item.outstandingAmount > 0 && (
                                    <div className="text-[10px] text-amber-700">Due: {formatINR(item.outstandingAmount)}</div>
                                  )}
                                </div>
                                <span className={`inline-block px-2 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(item.paymentStatus)}`}>
                                  {item.paymentStatus}
                                </span>
                                {!isPurchaseCancelledOrRejected &&
                                  selectedPurchase.status !== 'Draft' &&
                                  item.ledgerId &&
                                  item.outstandingAmount > 0.001 && (
                                    <button
                                      type="button"
                                      onClick={() =>
                                        openSettleDialog({
                                          ledgerId: item.ledgerId,
                                          label: item.expenseType || 'Logistics Payment',
                                          partyName: item.recipientName || 'Transporter',
                                          maxAmount: item.outstandingAmount,
                                          defaultMode: item.paymentMode || 'Cash',
                                        })
                                      }
                                      className="px-2.5 py-1 rounded-lg bg-amber-600 text-white text-[11px] font-semibold hover:bg-amber-700 cursor-pointer"
                                    >
                                      Pay
                                    </button>
                                  )}
                              </div>
                            </div>
                          ))}
                        </div>
                      </div>
                    )}

                    {/* Quick Inline Settlement Sub-form */}
                    {settlingTarget && (
                      <form
                        onSubmit={handleSubmitQuickSettle}
                        className="p-3.5 rounded-xl border border-[#0F766E]/30 bg-teal-50/40 space-y-2.5"
                      >
                        <div className="flex items-center justify-between">
                          <span className="font-bold text-[#0F766E] text-xs">
                            Record {settlingTarget.label} → {settlingTarget.partyName}
                          </span>
                          <button
                            type="button"
                            onClick={() => setSettlingTarget(null)}
                            className="text-xs text-[#64748B] hover:text-[#1F2937] cursor-pointer"
                          >
                            Cancel
                          </button>
                        </div>
                        <div className="grid grid-cols-1 sm:grid-cols-3 gap-2">
                          <input
                            type="number"
                            min="0.01"
                            step="0.01"
                            max={settlingTarget.maxAmount}
                            value={settleForm.amount}
                            onChange={(e) => setSettleForm((f) => ({ ...f, amount: e.target.value }))}
                            placeholder="Amount (₹)"
                            className="px-2.5 py-1.5 text-xs rounded-lg border border-[#E2E8F0] bg-white"
                            required
                          />
                          <select
                            value={settleForm.paymentMode}
                            onChange={(e) => setSettleForm((f) => ({ ...f, paymentMode: e.target.value }))}
                            className="px-2.5 py-1.5 text-xs rounded-lg border border-[#E2E8F0] bg-white"
                          >
                            <option value="Bank Transfer (NEFT/RTGS)">Bank Transfer (NEFT/RTGS)</option>
                            <option value="UPI">UPI</option>
                            <option value="Cash">Cash</option>
                            <option value="Cheque">Cheque</option>
                          </select>
                          <input
                            type="text"
                            value={settleForm.referenceNo}
                            onChange={(e) => setSettleForm((f) => ({ ...f, referenceNo: e.target.value }))}
                            placeholder="UTR / Receipt Ref (optional)"
                            className="px-2.5 py-1.5 text-xs rounded-lg border border-[#E2E8F0] bg-white"
                          />
                        </div>
                        <div className="flex justify-end">
                          <button
                            type="submit"
                            disabled={isSettlingPayment}
                            className="px-3.5 py-1.5 rounded-lg bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-semibold disabled:opacity-60 cursor-pointer"
                          >
                            {isSettlingPayment ? 'Saving Payment...' : 'Confirm Payment'}
                          </button>
                        </div>
                      </form>
                    )}
                  </div>

                  {/* Payment History Installments Table */}
                  {history.length > 0 && (
                    <div className="space-y-1.5 pt-1">
                      <span className="font-bold text-xs text-[#1F2937] block">
                        All Payment Installments ({history.length}):
                      </span>
                      <div className="max-h-36 overflow-y-auto rounded-xl border border-[#E2E8F0] bg-slate-50/50">
                        <table className="w-full text-left text-xs">
                          <thead className="bg-slate-100 text-[#64748B] border-b border-[#E2E8F0] text-[11px]">
                            <tr>
                              <th className="px-2.5 py-1">Receipt ID</th>
                              <th className="px-2.5 py-1">Recipient</th>
                              <th className="px-2.5 py-1">Date</th>
                              <th className="px-2.5 py-1">Mode</th>
                              <th className="px-2.5 py-1 text-right">Amount Paid</th>
                              <th className="px-2.5 py-1 text-right">Balance After</th>
                            </tr>
                          </thead>
                          <tbody className="divide-y divide-[#E2E8F0]">
                            {history.map((h, idx) => (
                              <tr key={h.id || idx}>
                                <td className="px-2.5 py-1 font-mono text-[#0F766E] font-bold">
                                  {h.paymentCode || `PAY-${idx + 1}`}
                                </td>
                                <td className="px-2.5 py-1">
                                  <span className="font-medium text-[#1F2937]">{h.partyName || '—'}</span>
                                  <span className="block text-[10px] text-[#64748B]">{h.partyCategory || 'Farmer'}</span>
                                </td>
                                <td className="px-2.5 py-1 whitespace-nowrap">
                                  {String(h.paymentDate || h.createdAt || '').slice(0, 10)}
                                </td>
                                <td className="px-2.5 py-1">{h.paymentMode || 'NEFT'}</td>
                                <td className="px-2.5 py-1 text-right font-bold text-emerald-600">
                                  {formatINR(h.paymentAmount || h.amount)}
                                </td>
                                <td className="px-2.5 py-1 text-right font-medium text-slate-700">
                                  {formatINR(h.balanceAfter)}
                                </td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    </div>
                  )}

                  {/* Details Breakdown */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 text-xs">
                    <div className="p-3 bg-slate-50 rounded-xl space-y-1.5">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        Farmer Supplier
                      </span>
                      <div className="font-bold text-[#1F2937]">
                        {selectedPurchase.farmerName || 'Farmer'}
                      </div>
                      {selectedPurchase.farmerMobile && (
                        <div className="text-[#64748B]">
                          {selectedPurchase.farmerMobile.startsWith('+')
                            ? selectedPurchase.farmerMobile
                            : `+91 ${selectedPurchase.farmerMobile}`}
                        </div>
                      )}
                      {selectedPurchase.farmerLocation && (
                        <div className="text-[#64748B]">{selectedPurchase.farmerLocation}</div>
                      )}
                    </div>

                    <div className="p-3 bg-slate-50 rounded-xl space-y-1.5">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        Produce Specs
                      </span>
                      <div>
                        <span className="text-[#64748B]">Crop: </span>
                        <span className="font-bold text-[#1F2937]">
                          {selectedPurchase.variety &&
                          selectedPurchase.variety !== 'Standard' &&
                          !selectedPurchase.cropName?.includes(selectedPurchase.variety)
                            ? `${selectedPurchase.cropName || 'Produce'} (${selectedPurchase.variety})`
                            : selectedPurchase.cropName || selectedPurchase.variety || 'Produce'}
                        </span>
                      </div>
                      <div>
                        <span className="text-[#64748B]">Quantity: </span>
                        <span className="font-bold text-[#1F2937]">
                          {formatQuantity(
                            selectedPurchase.quantity,
                            selectedPurchase.unit || 'Quintal'
                          )}
                        </span>
                      </div>
                      <div>
                        <span className="text-[#64748B]">Purchase Rate: </span>
                        <span className="font-bold text-[#1F2937]">
                          {formatINR(selectedPurchase.rate)} /{' '}
                          {selectedPurchase.unit || 'Quintal'}
                        </span>
                      </div>
                    </div>
                  </div>

                  {/* Cost Composition */}
                  <div className="p-3 bg-slate-50 rounded-xl space-y-1.5 text-xs">
                    <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                      Cost Composition
                    </span>
                    <div className="flex justify-between text-[#64748B]">
                      <span>Crop Subtotal (Farmer Payable):</span>
                      <span className="font-semibold text-[#1F2937]">
                        {formatINR(
                          selectedPurchase.subtotal ??
                            Number(selectedPurchase.quantity) * Number(selectedPurchase.rate)
                        )}
                      </span>
                    </div>
                    {logisticsTotal > 0 && (
                      <div className="flex justify-between text-[#64748B]">
                        <span>Historical Logistics Expenses:</span>
                        <span className="font-semibold text-[#1F2937]">
                          {formatINR(logisticsTotal)}
                        </span>
                      </div>
                    )}
                    <div className="flex justify-between text-[#0F766E] font-medium pt-1 border-t border-slate-200">
                      <span>
                        Inventory Cost per {selectedPurchase.unit || 'Quintal'}:
                      </span>
                      <span className="font-bold">
                        {formatINR(
                          selectedPurchase.averageCostPerUnit ??
                            (Number(selectedPurchase.quantity) > 0
                              ? Number(
                                  (
                                    Number(selectedPurchase.totalAmount) /
                                    Number(selectedPurchase.quantity)
                                  ).toFixed(2)
                                )
                              : Number(selectedPurchase.rate) || 0),
                          true
                        )}
                      </span>
                    </div>
                  </div>

                  {selectedPurchase.notes && (
                    <div className="p-3 bg-slate-50 rounded-xl text-xs">
                      <span className="font-semibold text-[#64748B] block mb-0.5">Notes:</span>
                      <p className="text-[#1F2937]">{selectedPurchase.notes}</p>
                    </div>
                  )}

                  {selectedPurchase.status !== 'Draft' && (
                    <FarmerTransportTrackingSection purchase={selectedPurchase} />
                  )}

                  <div className="flex items-center justify-between gap-2 pt-2 border-t border-[#E2E8F0]">
                    <button
                      type="button"
                      onClick={() =>
                        printDocumentSummary({
                          title: `Procurement Receipt – ${selectedPurchase.purchaseId || selectedPurchase.id}`,
                          subtitle: `Farmer Supplier: ${selectedPurchase.farmerName || 'Farmer'} | Purchase Date: ${selectedPurchase.purchaseDate || '—'}`,
                          portalLabel: 'Middleman Portal • ARPPB',
                          docType: 'PROCUREMENT RECEIPT',
                          date: selectedPurchase.purchaseDate || undefined,
                          metadata: [
                            { label: 'Purchase ID', value: selectedPurchase.purchaseId || selectedPurchase.id },
                            { label: 'Farmer Supplier', value: selectedPurchase.farmerName || 'Farmer' },
                            { label: 'Purchase Date', value: selectedPurchase.purchaseDate || '—' },
                            { label: 'Status', value: selectedPurchase.status || '—' },
                            { label: 'Farmer Mobile', value: selectedPurchase.farmerMobile || '—' },
                            { label: 'Farmer Payment Status', value: payStatus },
                            { label: 'Logistics Payment Status', value: logisticsStatus },
                            { label: 'Farmer Payable (Subtotal)', value: formatINR(farmerPayable) },
                            { label: 'Logistics Expenses', value: formatINR(logisticsTotal) },
                            { label: 'Farmer Paid Settled', value: formatINR(paid) },
                            { label: 'Farmer Due Balance', value: formatINR(due) },
                            { label: 'Total Landed Cost', value: formatINR(total) },
                          ],
                          items: [
                            {
                              Crop: selectedPurchase.cropName || '—',
                              Variety: selectedPurchase.variety || 'Standard',
                              Quantity: `${selectedPurchase.quantity ?? 0} ${selectedPurchase.unit || 'Quintal'}`,
                              'Rate / Unit': formatINR(selectedPurchase.rate || 0),
                              'Total Amount': formatINR(total),
                            },
                          ],
                        })
                      }
                      className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-semibold border border-[#C9D8B4] bg-[#FBFAF1] text-[#094C3D] hover:bg-[#E3EBD6] cursor-pointer"
                    >
                      <Printer className="w-3.5 h-3.5" />
                      <span>Print Receipt</span>
                    </button>
                    <button
                      type="button"
                      onClick={() => setSelectedPurchase(null)}
                      className="px-5 py-2 rounded-xl text-xs font-semibold bg-slate-100 hover:bg-slate-200 text-[#1F2937] cursor-pointer"
                    >
                      Close
                    </button>
                  </div>
                </>
              );
            })()}
          </div>
        </div>
      )}

      {/* Complete Incoming Vendor / Customer Order Details Modal (GET .../incoming/{source}/{orderId}) */}
      {liveSelectedSale && createPortal(
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 sm:p-6 bg-black/40 backdrop-blur-xs animate-fadeIn overscroll-contain">
          <div className="w-[min(94vw,66rem)] max-h-[min(85vh,calc(100vh-2rem))] bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] flex flex-col overflow-hidden">
            {(() => {
              const decisionStatus = normalizeIncomingOrderStatus(liveSelectedSale.orderStatus);
              const isCancelledOrRejected = decisionStatus === 'Rejected' || decisionStatus === 'Cancelled';
              const total = Number(liveSelectedSale.totalAmount ?? liveSelectedSale.finalAmount ?? 0);
              const received = Number(liveSelectedSale.paidAmount ?? 0);
              const due = isCancelledOrRejected
                ? 0
                : liveSelectedSale.dueAmount !== undefined && liveSelectedSale.dueAmount !== null
                  ? Number(liveSelectedSale.dueAmount)
                  : Math.max(0, total - received);
              const payStatus = isCancelledOrRejected
                ? 'Cancelled'
                : liveSelectedSale.paymentStatus || calculatePaymentStatus(total, received, due);
              const isPending = decisionStatus === 'Pending';
              const isOrderBusy = Boolean(
                processingOrderId &&
                  (processingOrderId === liveSelectedSale.saleId ||
                    processingOrderId === String(liveSelectedSale.orderId))
              );
              const unitRate = Number(liveSelectedSale.unitPrice ?? liveSelectedSale.rate ?? 0);
              const partyName = liveSelectedSale.isCustomer
                ? liveSelectedSale.customerName || 'Direct Customer'
                : liveSelectedSale.vendorName || liveSelectedSale.businessName || 'Registered Vendor';
              const partyCode = liveSelectedSale.isCustomer
                ? liveSelectedSale.customerCode || liveSelectedSale.customerId
                : liveSelectedSale.vendorCode || liveSelectedSale.vendorId;
              const partyEmail = liveSelectedSale.isCustomer
                ? liveSelectedSale.customerEmail || liveSelectedSale.email
                : liveSelectedSale.vendorEmail || liveSelectedSale.email;

              return (
                <>
                  {/* Fixed Modal Header */}
                  <div className="flex items-start justify-between gap-3 px-4 sm:px-6 pt-3.5 pb-2.5 border-b border-[#E2E8F0] shrink-0 bg-white">
                    <div>
                      <div className="flex flex-wrap items-center gap-2">
                        <h3 className="text-base sm:text-lg font-bold text-[#1F2937]">
                          Order{' '}
                          <span className="font-mono text-[#0F766E]">
                            #{String(liveSelectedSale.orderCode || liveSelectedSale.saleId || '').replace(/^#/, '')}
                          </span>
                        </h3>
                        <span className="inline-flex items-center px-2 py-0.5 rounded-md text-[11px] font-semibold bg-[#CCFBF1]/70 text-[#0F766E] border border-[#14B8A6]/30">
                          Source: {liveSelectedSale.orderSource}
                        </span>
                        {decisionStatus === 'Accepted' ? (
                          <span className="inline-flex items-center rounded-full border whitespace-nowrap select-none font-medium bg-emerald-50 text-[#15803D] border-emerald-200/80 px-2 py-0.5 text-[11px] gap-1">
                            <CheckCircle2 className="w-3 h-3" />
                            <span>Accepted</span>
                          </span>
                        ) : (
                          <StatusBadge status={decisionStatus} size="sm" />
                        )}
                        <span
                          className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(
                            payStatus
                          )}`}
                        >
                          {payStatus}
                        </span>
                      </div>
                      <p className="text-xs text-[#64748B] mt-1 flex flex-wrap items-center gap-2">
                        <span>Order Date: {formatDate(liveSelectedSale.orderDate || liveSelectedSale.salesDate)}</span>
                        {liveSelectedSale.billNumber && (
                          <span>
                            &bull; Bill No: <strong className="font-mono text-[#1F2937]">{liveSelectedSale.billNumber}</strong>
                          </span>
                        )}
                        {isLoadingSaleDetail && (
                          <span className="inline-flex items-center gap-1 text-[#0F766E]">
                            <Loader2 className="w-3 h-3 animate-spin" />
                            Loading details...
                          </span>
                        )}
                      </p>
                    </div>

                    <button
                      type="button"
                      onClick={() => {
                        activeDetailIdRef.current = null;
                        setSelectedSale(null);
                        setSaleDetailError('');
                      }}
                      className="p-1 rounded-lg text-[#94A3B8] hover:text-[#1F2937] hover:bg-slate-100 cursor-pointer"
                    >
                      <X className="w-5 h-5" />
                    </button>
                  </div>

                  {/* Scrollable Modal Body */}
                  <div className="flex-1 min-h-0 overflow-y-auto overflow-x-hidden overscroll-contain px-4 sm:px-6 py-3 space-y-3">

                  {saleDetailError && (
                    <div className="p-3 rounded-xl bg-amber-50 border border-amber-200 text-xs text-amber-800 flex items-center gap-2">
                      <AlertTriangle className="w-4 h-4 shrink-0" />
                      <span>{saleDetailError}</span>
                    </div>
                  )}

                  {/* Rejection Reason Banner (when Rejected) */}
                  {decisionStatus === 'Rejected' && liveSelectedSale.rejectionReason && (
                    <div className="p-3 rounded-xl bg-rose-50 border border-rose-200 text-xs text-rose-800 flex items-start gap-2">
                      <AlertTriangle className="w-4 h-4 text-rose-600 shrink-0 mt-0.5" />
                      <div>
                        <span className="font-bold block">Rejection Reason</span>
                        <p className="mt-0.5">{liveSelectedSale.rejectionReason}</p>
                      </div>
                    </div>
                  )}

                  {/* 7-Stage Order Fulfilment Pipeline (Incoming Vendor & Customer Orders) */}
                  {!liveSelectedSale.isLegacySale && (
                    <CustomerOrderFulfilmentTimeline
                      currentStatus={
                        liveSelectedSale.fulfilmentStatus ||
                        (decisionStatus === 'Pending'
                          ? 'New'
                          : decisionStatus === 'Accepted'
                          ? liveSelectedSale.status || 'Confirmed'
                          : decisionStatus)
                      }
                      timeline={liveSelectedSale.timeline || []}
                      cancellationReason={liveSelectedSale.rejectionReason || ''}
                    />
                  )}

                  {/* 3-Card Financial Overview */}
                  <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5">
                    <div className="p-2.5 bg-teal-50/50 rounded-xl border border-teal-100">
                      <span className="text-[11px] text-[#64748B] block">Total Amount</span>
                      <span className="text-base font-black text-[#0F766E] tabular-nums">
                        {formatINR(total)}
                      </span>
                    </div>
                    <div className="p-2.5 bg-emerald-50/50 rounded-xl border border-emerald-100">
                      <span className="text-[11px] text-emerald-700 block">Paid Amount</span>
                      <span className="text-base font-black text-emerald-700 tabular-nums">
                        {formatINR(received)}
                      </span>
                    </div>
                    <div className="p-2.5 bg-amber-50/50 rounded-xl border border-amber-100">
                      <span className="text-[11px] text-amber-700 block">Due Balance</span>
                      <span className="text-base font-black text-amber-700 tabular-nums">
                        {formatINR(due)}
                      </span>
                    </div>
                  </div>

                  {/* Buyer (Vendor / Customer) & Product Details */}
                  <div className="grid grid-cols-1 md:grid-cols-2 gap-3 text-xs">
                    <div className="p-3 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-1.5">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        {liveSelectedSale.isCustomer ? 'Customer Details' : 'Vendor Details'}
                      </span>
                      <div className="font-bold text-sm text-[#1F2937]">{partyName}</div>
                      {partyCode && (
                        <div className="font-mono text-[11px] text-[#0F766E]">Code: {partyCode}</div>
                      )}
                      {!liveSelectedSale.isCustomer && liveSelectedSale.vendorContactPerson && (
                        <div className="text-[#64748B]">
                          Contact Person:{' '}
                          <strong className="text-[#1F2937]">
                            {liveSelectedSale.vendorContactPerson}
                          </strong>
                        </div>
                      )}
                      {liveSelectedSale.mobile && (
                        <div className="text-[#64748B] flex items-center gap-1.5">
                          <Phone className="w-3.5 h-3.5 text-[#0F766E] shrink-0" />
                          <span className="font-mono">{liveSelectedSale.mobile}</span>
                        </div>
                      )}
                      {partyEmail && (
                        <div className="text-[#64748B] flex items-center gap-1.5">
                          <Mail className="w-3.5 h-3.5 text-[#0F766E] shrink-0" />
                          <span>{partyEmail}</span>
                        </div>
                      )}
                      {liveSelectedSale.deliveryAddress && (
                        <div className="text-[#64748B] flex items-start gap-1.5 pt-0.5">
                          <MapPin className="w-3.5 h-3.5 text-[#0F766E] shrink-0 mt-0.5" />
                          <span>{liveSelectedSale.deliveryAddress}</span>
                        </div>
                      )}
                    </div>

                    <div className="p-3 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-1.5">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        Product &amp; Pricing Breakdown
                      </span>
                      <div className="font-bold text-sm text-[#1F2937]">
                        {liveSelectedSale.productName || liveSelectedSale.cropName || 'Agricultural Produce'}
                      </div>
                      {liveSelectedSale.productDescription && (
                        <div className="text-[#64748B]">
                          Description:{' '}
                          <span className="font-medium text-[#1F2937]">
                            {liveSelectedSale.productDescription}
                          </span>
                        </div>
                      )}
                      <div className="flex justify-between text-[#64748B] pt-1 border-t border-slate-200/80">
                        <span>Quantity &amp; Unit:</span>
                        <span className="font-bold text-[#1F2937] tabular-nums">
                          {formatQuantity(
                            liveSelectedSale.quantity || 0,
                            liveSelectedSale.unit || 'Quintal'
                          )}
                        </span>
                      </div>
                      <div className="flex justify-between text-[#64748B]">
                        <span>Unit Price:</span>
                        <span className="font-semibold text-[#1F2937] tabular-nums">
                          {formatINR(unitRate)} / {liveSelectedSale.unit || 'Quintal'}
                        </span>
                      </div>
                      <div className="flex justify-between text-[#0F766E] font-bold pt-1 border-t border-slate-200/80">
                        <span>Total Amount:</span>
                        <span className="tabular-nums">{formatINR(total)}</span>
                      </div>
                    </div>
                  </div>

                  {/* Payment & Decision Metadata + Order Notes (2-column when notes/docs exist) */}
                  {(() => {
                    const resolvedUtr =
                      liveSelectedSale.utrNumber ||
                      liveSelectedSale.transactionReference ||
                      liveSelectedSale.paymentReference ||
                      liveSelectedSale.referenceNumber ||
                      '';
                    const hasNotesOrDocs = Boolean(
                      liveSelectedSale.orderNotes || liveSelectedSale.supportingDocuments
                    );
                    return (
                  <div className={`grid grid-cols-1 ${hasNotesOrDocs ? 'md:grid-cols-2' : ''} gap-3 text-xs`}>
                  <div className="p-3 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-2 text-xs">
                    <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                      Payment &amp; Decision Information
                    </span>
                    <div className="flex flex-wrap items-center gap-x-4 gap-y-1.5 text-[11px] text-[#64748B]">
                      <span>
                        Payment Status: <strong className="text-[#1F2937]">{payStatus}</strong>
                      </span>
                      {liveSelectedSale.paymentMethod && (
                        <span>
                          Payment Method:{' '}
                          <strong className="text-[#1F2937]">{liveSelectedSale.paymentMethod}</strong>
                        </span>
                      )}
                      {liveSelectedSale.otpStatus && (
                        <span>
                          OTP Status:{' '}
                          <strong className="text-[#1F2937]">{liveSelectedSale.otpStatus}</strong>
                        </span>
                      )}
                      {liveSelectedSale.decisionAt && (
                        <span>
                          Decision Date:{' '}
                          <strong className="text-[#1F2937]">
                            {formatDate(liveSelectedSale.decisionAt)}
                          </strong>
                        </span>
                      )}
                      {liveSelectedSale.decisionByName && (
                        <span>
                          Decided By:{' '}
                          <strong className="text-[#1F2937]">
                            {liveSelectedSale.decisionByName}
                          </strong>
                        </span>
                      )}
                    </div>

                    {(liveSelectedSale.isCustomer || Boolean(resolvedUtr)) && (
                      <div className="pt-2 border-t border-slate-200/80 flex flex-wrap items-center justify-between gap-2 text-xs">
                        <span className="text-[#64748B] font-semibold">UTR Number</span>
                        {resolvedUtr ? (
                          <span
                            className="font-mono font-bold text-[#0F766E] bg-[#CCFBF1]/60 border border-[#14B8A6]/30 px-2.5 py-0.5 rounded-lg break-all"
                            title={resolvedUtr}
                          >
                            {resolvedUtr}
                          </span>
                        ) : (
                          <span className="text-[#64748B] font-medium">N/A</span>
                        )}
                      </div>
                    )}
                  </div>

                  {hasNotesOrDocs && (
                    <div className="p-3 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-1.5 text-xs">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        Order Notes &amp; Documents
                      </span>
                      {liveSelectedSale.orderNotes && (
                        <p className="text-[#1F2937] leading-relaxed">
                          {liveSelectedSale.orderNotes}
                        </p>
                      )}
                      {liveSelectedSale.supportingDocuments && (
                        <div className="text-[11px] text-[#64748B] flex items-center gap-1.5">
                          <FileText className="w-3.5 h-3.5 text-[#0F766E] shrink-0" />
                          <span>
                            Supporting Documents:{' '}
                            <strong className="text-[#1F2937]">
                              {liveSelectedSale.supportingDocuments}
                            </strong>
                          </span>
                        </div>
                      )}
                    </div>
                  )}
                  </div>
                    );
                  })()}

                  {/* Customer Payment Summary & UTR Verification */}
                  {liveSelectedSale.isCustomer && (
                    <CustomerPaymentVerificationSection
                      order={liveSelectedSale}
                      isCancelledOrRejected={isCancelledOrRejected}
                      onPaymentUpdated={handleCustomerPaymentUpdated}
                    />
                  )}

                  {/* Vendor Payment Summary & UTR Verification (shown for ALL Sales to Vendors orders) */}
                  {!liveSelectedSale.isCustomer && (
                    <VendorPaymentVerificationSection
                      order={liveSelectedSale}
                      isCancelledOrRejected={isCancelledOrRejected}
                      onPaymentUpdated={handleVendorPaymentUpdated}
                    />
                  )}

                  <VendorOrderTransportSection
                    order={liveSelectedSale}
                    isAccepted={decisionStatus === 'Accepted'}
                    onDispatchUpdated={!liveSelectedSale.isLegacySale ? handleOrderDispatchUpdated : undefined}
                  />
                  </div>

                  {/* Fixed Modal Footer Actions: Accept / Reject for Pending orders; locked status for Accepted/Rejected */}
                  <div className="flex flex-wrap items-center justify-between gap-2.5 px-4 sm:px-6 py-3 border-t border-[#E2E8F0] shrink-0 bg-white">
                    <div>
                      {decisionStatus === 'Accepted' && (
                        <span className="inline-flex items-center gap-1.5 text-xs font-semibold text-emerald-700">
                          <CheckCircle2 className="w-4 h-4" />
                          <span>Order Accepted &mdash; Decision Finalized</span>
                        </span>
                      )}
                      {decisionStatus === 'Rejected' && (
                        <span className="inline-flex items-center gap-1.5 text-xs font-semibold text-rose-700">
                          <XCircle className="w-4 h-4" />
                          <span>Order Rejected &mdash; Decision Finalized</span>
                        </span>
                      )}
                    </div>

                    <div className="flex items-center gap-2 ml-auto">
                      {!liveSelectedSale.isLegacySale &&
                        decisionStatus === 'Accepted' &&
                        (() => {
                          const currentStage = normalizeMiddlemanPipelineStatus(
                            liveSelectedSale.fulfilmentStatus || 'Confirmed'
                          );
                          const nextStage = VALID_MIDDLEMAN_FULFILMENT_TRANSITIONS[currentStage] || null;
                          if (!nextStage) return null;
                          return (
                            <button
                              type="button"
                              disabled={updatingFulfilmentStage}
                              onClick={() => handleAdvanceOrderFulfilment(liveSelectedSale, nextStage)}
                              className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 shadow-xs transition-colors cursor-pointer"
                            >
                              {updatingFulfilmentStage ? (
                                <Loader2 className="w-3.5 h-3.5 animate-spin" />
                              ) : (
                                <ArrowRight className="w-3.5 h-3.5" />
                              )}
                              <span>Mark as {nextStage}</span>
                            </button>
                          );
                        })()}

                      {isPending && (
                        <>
                          <button
                            type="button"
                            disabled={Boolean(processingOrderId)}
                            onClick={() => handlePromptRejectOrder(liveSelectedSale)}
                            className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold border border-rose-200 bg-rose-50 text-rose-700 hover:bg-rose-600 hover:text-white disabled:opacity-50 transition-colors cursor-pointer"
                          >
                            <XCircle className="w-3.5 h-3.5" />
                            <span>Reject Order</span>
                          </button>

                          <button
                            type="button"
                            disabled={Boolean(processingOrderId)}
                            onClick={() => handlePromptAcceptOrder(liveSelectedSale)}
                            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 shadow-xs transition-colors cursor-pointer"
                          >
                            {isOrderBusy ? (
                              <Loader2 className="w-3.5 h-3.5 animate-spin" />
                            ) : (
                              <Check className="w-3.5 h-3.5" />
                            )}
                            <span>Accept Order</span>
                          </button>
                        </>
                      )}

                      <button
                        type="button"
                        onClick={() =>
                          printDocumentSummary({
                            title: `${liveSelectedSale.isCustomer ? 'Customer' : 'Vendor'} Sale Invoice – ${liveSelectedSale.orderCode || liveSelectedSale.saleId || liveSelectedSale.id}`,
                            subtitle: `Transaction Ref: ${liveSelectedSale.saleId || liveSelectedSale.transactionId || '—'} | Buyer: ${liveSelectedSale.buyerName || liveSelectedSale.businessName || liveSelectedSale.customerName || '—'}`,
                            portalLabel: 'Middleman Portal • ARPPB',
                            docType: 'COMMERCIAL INVOICE',
                            date: String(liveSelectedSale.orderDate || liveSelectedSale.saleDate || liveSelectedSale.createdAt || '').slice(0, 10) || undefined,
                            metadata: [
                              { label: 'Order / Sale ID', value: liveSelectedSale.orderCode || liveSelectedSale.saleId || liveSelectedSale.id },
                              { label: 'Transaction Ref', value: liveSelectedSale.saleId || liveSelectedSale.transactionId || '—' },
                              { label: 'Order Date', value: String(liveSelectedSale.orderDate || liveSelectedSale.saleDate || liveSelectedSale.createdAt || '—').slice(0, 10) },
                              { label: 'Order Status', value: liveSelectedSale.orderStatus || liveSelectedSale.status || '—' },
                              { label: liveSelectedSale.isCustomer ? 'Customer Name' : 'Vendor / Business', value: liveSelectedSale.buyerName || liveSelectedSale.businessName || liveSelectedSale.customerName || '—' },
                              { label: 'Buyer Mobile', value: liveSelectedSale.buyerMobile || liveSelectedSale.mobile || '—' },
                              { label: 'Delivery Address', value: liveSelectedSale.deliveryAddress || liveSelectedSale.deliveryLocation || '—' },
                              { label: 'Payment Status', value: liveSelectedSale.paymentStatus || '—' },
                              { label: 'UTR Number', value: liveSelectedSale.utrNumber || 'N/A' },
                              { label: 'Total Amount', value: formatINR(liveSelectedSale.totalAmount || 0) },
                            ],
                            items: [
                              {
                                Product: liveSelectedSale.cropName || liveSelectedSale.productName || '—',
                                Variety: liveSelectedSale.variety || liveSelectedSale.cropVariety || 'Standard',
                                Quantity: `${liveSelectedSale.quantity ?? 0} ${liveSelectedSale.unit || 'Quintal'}`,
                                'Rate / Unit': formatINR(liveSelectedSale.ratePerUnit || liveSelectedSale.pricePerUnit || liveSelectedSale.rate || 0),
                                'Total Amount': formatINR(liveSelectedSale.totalAmount || 0),
                              },
                            ],
                          })
                        }
                        className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-semibold border border-[#C9D8B4] bg-[#FBFAF1] text-[#094C3D] hover:bg-[#E3EBD6] cursor-pointer"
                      >
                        <Printer className="w-3.5 h-3.5" />
                        <span>Print Invoice</span>
                      </button>

                      <button
                        type="button"
                        onClick={() => {
                          activeDetailIdRef.current = null;
                          setSelectedSale(null);
                          setSaleDetailError('');
                        }}
                        className="px-4 py-2 rounded-xl text-xs font-semibold bg-slate-100 hover:bg-slate-200 text-[#1F2937] cursor-pointer"
                      >
                        Close
                      </button>
                    </div>
                  </div>
                </>
              );
            })()}
          </div>
        </div>,
        document.body
      )}

      {/* Accept Order Confirmation Modal (POST .../incoming/{source}/{orderId}/accept) */}
      {acceptingOrder && createPortal(
        <div className="fixed inset-0 z-[60] flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn overscroll-contain">
          <div className="w-full max-w-md bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-5 sm:p-6 space-y-4">
            <div className="flex items-start justify-between gap-3">
              <div className="flex items-center gap-2.5">
                <div className="w-9 h-9 rounded-xl bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center shrink-0">
                  <CheckCircle2 className="w-5 h-5" />
                </div>
                <div>
                  <h3 className="text-base font-bold text-[#1F2937]">
                    Confirm Order Acceptance
                  </h3>
                  <p className="text-xs text-[#64748B]">
                    Order{' '}
                    <span className="font-mono font-bold text-[#0F766E]">
                      {acceptingOrder.orderCode || acceptingOrder.saleId}
                    </span>{' '}
                    &bull; Source: {acceptingOrder.orderSource}
                  </p>
                </div>
              </div>
              <button
                type="button"
                disabled={Boolean(processingOrderId)}
                onClick={() => setAcceptingOrder(null)}
                className="text-[#94A3B8] hover:text-[#1F2937] disabled:opacity-50 cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            {acceptError && (
              <div className="p-3 rounded-xl bg-rose-50 border border-rose-200 text-xs text-rose-700 font-medium flex items-start gap-2">
                <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" />
                <span>{acceptError}</span>
              </div>
            )}

            <div className="p-3.5 rounded-xl bg-slate-50 border border-[#E2E8F0] space-y-1.5 text-xs">
              <div className="flex justify-between">
                <span className="text-[#64748B]">
                  {acceptingOrder.isCustomer ? 'Customer:' : 'Vendor:'}
                </span>
                <span className="font-bold text-[#1F2937]">
                  {acceptingOrder.isCustomer
                    ? acceptingOrder.customerName || 'Direct Customer'
                    : acceptingOrder.vendorName || acceptingOrder.businessName || 'Registered Vendor'}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Product &amp; Quantity:</span>
                <span className="font-semibold text-[#1F2937]">
                  {acceptingOrder.productName || acceptingOrder.cropName} &mdash;{' '}
                  {formatQuantity(acceptingOrder.quantity || 0, acceptingOrder.unit || 'Quintal')}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Total Amount:</span>
                <span className="font-bold text-[#0F766E] tabular-nums">
                  {formatINR(acceptingOrder.totalAmount ?? acceptingOrder.finalAmount ?? 0)}
                </span>
              </div>
            </div>

            <p className="text-xs text-[#64748B] leading-relaxed">
              Are you sure you want to accept this pending order? Once confirmed by the server, the order status will update to <strong>Accepted</strong> and further accept/reject decisions will be disabled.
            </p>

            <div className="flex items-center justify-end gap-2.5 pt-2 border-t border-[#E2E8F0]">
              <button
                type="button"
                disabled={Boolean(processingOrderId)}
                onClick={() => setAcceptingOrder(null)}
                className="px-4 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] hover:bg-slate-50 text-[#1F2937] disabled:opacity-50 cursor-pointer"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={Boolean(processingOrderId)}
                onClick={handleConfirmAcceptOrder}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] hover:bg-[#115E59] text-white disabled:opacity-50 shadow-xs cursor-pointer"
              >
                {processingOrderId ? (
                  <>
                    <Loader2 className="w-3.5 h-3.5 animate-spin" />
                    <span>Accepting...</span>
                  </>
                ) : (
                  <>
                    <Check className="w-3.5 h-3.5" />
                    <span>Confirm Accept</span>
                  </>
                )}
              </button>
            </div>
          </div>
        </div>,
        document.body
      )}

      {/* Reject Order Modal (POST .../incoming/{source}/{orderId}/reject with { rejectionReason }) */}
      {rejectingOrder && createPortal(
        <div className="fixed inset-0 z-[60] flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn overscroll-contain">
          <form
            onSubmit={handleConfirmRejectOrder}
            className="w-full max-w-md bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-5 sm:p-6 space-y-4"
          >
            <div className="flex items-start justify-between gap-3">
              <div className="flex items-center gap-2.5">
                <div className="w-9 h-9 rounded-xl bg-rose-50 text-rose-600 flex items-center justify-center shrink-0">
                  <AlertTriangle className="w-5 h-5" />
                </div>
                <div>
                  <h3 className="text-base font-bold text-[#1F2937]">
                    Reject Order &bull; {rejectingOrder.orderCode || rejectingOrder.saleId}
                  </h3>
                  <p className="text-xs text-[#64748B]">
                    Provide a rejection reason (3&ndash;500 characters) and confirm.
                  </p>
                </div>
              </div>
              <button
                type="button"
                disabled={Boolean(processingOrderId)}
                onClick={() => setRejectingOrder(null)}
                className="text-[#94A3B8] hover:text-[#1F2937] disabled:opacity-50 cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            {rejectError && (
              <div className="p-3 rounded-xl bg-rose-50 border border-rose-200 text-xs text-rose-700 font-medium flex items-start gap-2">
                <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" />
                <span>{rejectError}</span>
              </div>
            )}

            <div className="p-3.5 rounded-xl bg-slate-50 border border-[#E2E8F0] space-y-1.5 text-xs">
              <div className="flex justify-between">
                <span className="text-[#64748B]">
                  {rejectingOrder.isCustomer ? 'Customer:' : 'Vendor:'}
                </span>
                <span className="font-bold text-[#1F2937]">
                  {rejectingOrder.isCustomer
                    ? rejectingOrder.customerName || 'Direct Customer'
                    : rejectingOrder.vendorName || rejectingOrder.businessName || 'Registered Vendor'}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Product &amp; Quantity:</span>
                <span className="font-semibold text-[#1F2937]">
                  {rejectingOrder.productName || rejectingOrder.cropName} &mdash;{' '}
                  {formatQuantity(rejectingOrder.quantity || 0, rejectingOrder.unit || 'Quintal')}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Total Amount:</span>
                <span className="font-bold text-[#0F766E] tabular-nums">
                  {formatINR(rejectingOrder.totalAmount ?? rejectingOrder.finalAmount ?? 0)}
                </span>
              </div>
            </div>

            <div className="space-y-1.5 text-xs">
              <div className="flex items-center justify-between">
                <label htmlFor="middleman-reject-reason" className="font-bold text-[#1F2937]">
                  Rejection Reason <span className="text-rose-600">*</span>
                </label>
                <span className="text-[11px] text-[#64748B]">
                  {rejectReason.trim().length}/{MAX_REJECTION_REASON_LENGTH}
                </span>
              </div>
              <textarea
                id="middleman-reject-reason"
                rows={3}
                maxLength={MAX_REJECTION_REASON_LENGTH}
                value={rejectReason}
                disabled={Boolean(processingOrderId)}
                onChange={(e) => {
                  setRejectReason(e.target.value);
                  if (rejectError) setRejectError('');
                }}
                placeholder="e.g., Requested grade/quantity unavailable for delivery schedule"
                className="w-full px-3 py-2 rounded-xl border border-[#E2E8F0] text-xs text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-rose-500/25 focus:border-rose-400 disabled:opacity-60"
              />
            </div>

            <div className="flex items-center justify-end gap-2.5 pt-2 border-t border-[#E2E8F0]">
              <button
                type="button"
                disabled={Boolean(processingOrderId)}
                onClick={() => setRejectingOrder(null)}
                className="px-4 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] hover:bg-slate-50 text-[#1F2937] disabled:opacity-50 cursor-pointer"
              >
                Keep Pending
              </button>
              <button
                type="submit"
                disabled={Boolean(processingOrderId) || rejectReason.trim().length < MIN_REJECTION_REASON_LENGTH}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-rose-600 hover:bg-rose-700 text-white disabled:opacity-50 shadow-xs cursor-pointer"
              >
                {processingOrderId ? (
                  <>
                    <Loader2 className="w-3.5 h-3.5 animate-spin" />
                    <span>Rejecting...</span>
                  </>
                ) : (
                  <>
                    <XCircle className="w-3.5 h-3.5" />
                    <span>Confirm Rejection</span>
                  </>
                )}
              </button>
            </div>
          </form>
        </div>,
        document.body
      )}

      <ConfirmDialog
        isOpen={Boolean(deletingDraft)}
        title="Delete Saved Draft"
        message={`Delete draft ${deletingDraft?.label || ''}? This action cannot be undone.`}
        confirmLabel="Delete Draft"
        isDanger
        onCancel={() => setDeletingDraft(null)}
        onConfirm={async () => {
          const current = deletingDraft;
          setDeletingDraft(null);
          if (!current) return;
          try {
            if (current.type === 'purchase') {
              await deletePurchase(current.item.purchaseId || current.item.id);
            } else if (current.type === 'vendor') {
              await deleteVendorSale(current.item.saleId || current.item.id);
            } else {
              await deleteCustomerSale(current.item.saleId || current.item.id);
            }
            toast.success(`Draft ${current.label} deleted.`);
          } catch (err) {
            toast.error(err?.response?.data?.message || err?.message || 'Unable to delete draft.');
          }
        }}
      />
    </div>
  );
};

export default SalesHistoryPage;
