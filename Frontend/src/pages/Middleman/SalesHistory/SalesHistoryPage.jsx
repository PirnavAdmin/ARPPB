import React, { useState, useMemo, useEffect, useCallback, useRef } from 'react';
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
  CheckCircle2,
} from 'lucide-react';
import { toast } from 'sonner';
import { useMiddleman } from '../../../context/middleman';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { PurchaseHistoryTable } from '../components/history/PurchaseHistoryTable';
import { VendorSalesTable } from '../components/history/VendorSalesTable';
import { CustomerSalesTable } from '../components/history/CustomerSalesTable';
import { SearchInput } from '../components/common/SearchInput';
import { FilterDropdown } from '../components/common/FilterDropdown';
import { Pagination } from '../components/common/Pagination';
import { SectionCard } from '../components/common/SectionCard';
import { StatusBadge } from '../components/common/StatusBadge';
import { CROP_LIST } from '../../../utils/middleman/transactionHelpers';
import { formatINR, formatDate, formatQuantity } from '../../../utils/middleman/formatters';
import { isDateInRange } from '../../../utils/formatDate';
import { fetchMiddlemanPurchaseByIdApi } from '../../../services/middlemanPurchaseService';
import { fetchMiddlemanVendorSaleByIdApi } from '../../../services/middlemanVendorService';
import { fetchMiddlemanCustomerSaleByIdApi } from '../../../services/middlemanCustomerService';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../utils/middleman/paymentStatusHelpers';

const ORDER_DECISION_FILTERS = ['ALL', 'Pending', 'Accepted', 'Rejected'];
const DATE_RANGE_PRESETS = [
  'All Time',
  'Today',
  'Last 7 Days',
  'Last 30 Days',
  'This Month',
  'Last Month',
  'Custom Range',
];
const MAX_REJECTION_REASON_LENGTH = 500;

function normalizeOrderDecisionStatus(record = {}) {
  const otp = String(record.otpStatus || '').trim().toLowerCase();
  const st = String(record.status || '').trim().toLowerCase();
  if (otp === 'draft' || st === 'draft') return 'Draft';
  if (
    otp === 'confirmed' ||
    otp === 'verified' ||
    st === 'completed' ||
    st === 'confirmed' ||
    st === 'accepted'
  ) {
    return 'Accepted';
  }
  if (otp === 'rejected' || st === 'cancelled' || st === 'rejected') {
    return 'Rejected';
  }
  return 'Pending';
}

function extractRejectionInfo(record = {}, matchedConfirmation = null) {
  const directReason =
    record.rejectionReason ||
    record.cancelReason ||
    matchedConfirmation?.rejectionReason ||
    '';
  const combinedNotes = `${record.notes || ''} ${matchedConfirmation?.notes || ''}`;
  const bracketMatch = combinedNotes.match(/\[Rejected:\s*([^\]]+)\]/i);
  const extractedReason = (directReason || (bracketMatch ? bracketMatch[1] : '')).trim();
  const cleanNotes = String(record.notes || '')
    .replace(/\s*\[Rejected:\s*[^\]]+\]/gi, '')
    .trim();

  return {
    rejectionReason: extractedReason,
    cleanNotes,
  };
}

export const SalesHistoryPage = () => {
  const location = useLocation();
  const navigate = useNavigate();
  const {
    purchases,
    vendorSales,
    customerSales,
    confirmations,
    loadingStates,
    refreshPurchases,
    refreshVendorSales,
    refreshCustomerSales,
    refreshConfirmations,
    confirmTransaction,
    rejectTransaction,
  } = useMiddleman();

  // Active tab: 'farmer' (1st), 'vendor' (2nd), or 'customer' (3rd)
  const [activeTab, setActiveTab] = useState(() => {
    if (location.state?.activeTab === 'vendor') return 'vendor';
    if (location.state?.activeTab === 'customer') return 'customer';
    return 'farmer';
  });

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
  const [selectedSale, setSelectedSale] = useState(null);
  const [isLoadingSaleDetail, setIsLoadingSaleDetail] = useState(false);

  // Accept / Reject confirmation & submission states
  const [acceptingOrder, setAcceptingOrder] = useState(null);
  const [acceptError, setAcceptError] = useState('');
  const [rejectingOrder, setRejectingOrder] = useState(null);
  const [rejectReason, setRejectReason] = useState('');
  const [rejectError, setRejectError] = useState('');
  const [processingOrderId, setProcessingOrderId] = useState(null);
  const actionInFlightRef = useRef(false);
  const activeDetailIdRef = useRef(null);

  useEffect(() => {
    if (activeTab === 'farmer') {
      refreshPurchases?.();
    } else if (activeTab === 'vendor') {
      refreshVendorSales?.();
      refreshConfirmations?.();
    } else {
      refreshCustomerSales?.();
      refreshConfirmations?.();
    }
  }, [activeTab, refreshPurchases, refreshVendorSales, refreshCustomerSales, refreshConfirmations]);

  useEffect(() => {
    if (location.state?.activeTab) {
      setActiveTab(location.state.activeTab);
    }
    if (location.state?.partyFilter) {
      setSearchTerm(location.state.partyFilter);
    }
  }, [location.state]);

  // Lookup confirmation metadata by TransactionId (for rejection reasons / confirmation codes)
  const confirmationByTxnId = useMemo(() => {
    const map = new Map();
    (confirmations || []).forEach((c) => {
      const txnId = String(c?.transactionId || '').trim();
      if (txnId) {
        map.set(txnId.toLowerCase(), c);
      }
    });
    return map;
  }, [confirmations]);

  const enrichVendorOrder = useCallback(
    (s) => {
      if (!s) return s;
      const txnKey = String(s.saleId || '').trim().toLowerCase();
      const matchedConf = txnKey ? confirmationByTxnId.get(txnKey) : null;
      const decisionStatus = normalizeOrderDecisionStatus(s);
      const { rejectionReason, cleanNotes } = extractRejectionInfo(s, matchedConf);
      const isVendorPortalOrder = String(s.saleId || '').toUpperCase().startsWith('PUR-');
      return {
        ...s,
        isCustomer: false,
        orderSource: s.orderSource || (isVendorPortalOrder ? 'Vendor Portal' : 'Vendor'),
        decisionStatus,
        rejectionReason,
        cleanNotes,
        confirmationCode: matchedConf?.confirmationCode || s.confirmationCode || null,
      };
    },
    [confirmationByTxnId]
  );

  const enrichCustomerOrder = useCallback(
    (s) => {
      if (!s) return s;
      const txnKey = String(s.saleId || '').trim().toLowerCase();
      const matchedConf = txnKey ? confirmationByTxnId.get(txnKey) : null;
      const decisionStatus = normalizeOrderDecisionStatus(s);
      const { rejectionReason, cleanNotes } = extractRejectionInfo(s, matchedConf);
      return {
        ...s,
        isCustomer: true,
        orderSource: s.orderSource || 'Customer',
        decisionStatus,
        rejectionReason,
        cleanNotes,
        confirmationCode: matchedConf?.confirmationCode || s.confirmationCode || null,
      };
    },
    [confirmationByTxnId]
  );

  const enrichedVendorOrders = useMemo(
    () => (vendorSales || []).map(enrichVendorOrder),
    [vendorSales, enrichVendorOrder]
  );

  const enrichedCustomerOrders = useMemo(
    () => (customerSales || []).map(enrichCustomerOrder),
    [customerSales, enrichCustomerOrder]
  );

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

  // Decision counts for the currently active Sales tab (Vendor or Customer)
  const activeOrderDecisionCounts = useMemo(() => {
    const sourceList = activeTab === 'vendor' ? enrichedVendorOrders : enrichedCustomerOrders;
    return {
      ALL: sourceList.length,
      Pending: sourceList.filter((o) => o.decisionStatus === 'Pending').length,
      Accepted: sourceList.filter((o) => o.decisionStatus === 'Accepted').length,
      Rejected: sourceList.filter((o) => o.decisionStatus === 'Rejected').length,
    };
  }, [activeTab, enrichedVendorOrders, enrichedCustomerOrders]);

  // 1. Filter Farmer Purchases (existing behavior preserved)
  const filteredPurchases = useMemo(() => {
    return purchases.filter((p) => {
      const matchSearch =
        !searchTerm ||
        (p.purchaseId && p.purchaseId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (p.farmerName && p.farmerName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (p.cropName && p.cropName.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchCrop = cropFilter === 'ALL' || p.cropName === cropFilter;
      const matchOtp = otpFilter === 'ALL' || p.otpStatus === otpFilter;

      return matchSearch && matchCrop && matchOtp;
    });
  }, [purchases, searchTerm, cropFilter, otpFilter]);

  // 2. Filter Vendor Sales & Incoming Vendor Orders
  const filteredVendorSales = useMemo(() => {
    return enrichedVendorOrders.filter((s) => {
      const matchSearch =
        !searchTerm ||
        (s.saleId && s.saleId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.vendorId && s.vendorId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.businessName && s.businessName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.vendorName && s.vendorName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.cropName && s.cropName.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchCrop = cropFilter === 'ALL' || s.cropName === cropFilter;
      const matchOtp = otpFilter === 'ALL' || s.otpStatus === otpFilter;
      const matchDecision = decisionFilter === 'ALL' || s.decisionStatus === decisionFilter;
      const matchDate = matchesActiveDateRange(s.salesDate);

      return matchSearch && matchCrop && matchOtp && matchDecision && matchDate;
    });
  }, [enrichedVendorOrders, searchTerm, cropFilter, otpFilter, decisionFilter, matchesActiveDateRange]);

  // 3. Filter Customer Sales & Incoming Customer Orders
  const filteredCustomerSales = useMemo(() => {
    return enrichedCustomerOrders.filter((s) => {
      const matchSearch =
        !searchTerm ||
        (s.saleId && s.saleId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.customerId && s.customerId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.customerName && s.customerName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.cropName && s.cropName.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchCrop = cropFilter === 'ALL' || s.cropName === cropFilter;
      const matchOtp = otpFilter === 'ALL' || s.otpStatus === otpFilter;
      const matchDecision = decisionFilter === 'ALL' || s.decisionStatus === decisionFilter;
      const matchDate = matchesActiveDateRange(s.salesDate);

      return matchSearch && matchCrop && matchOtp && matchDecision && matchDate;
    });
  }, [enrichedCustomerOrders, searchTerm, cropFilter, otpFilter, decisionFilter, matchesActiveDateRange]);

  const currentDataset =
    activeTab === 'farmer'
      ? filteredPurchases
      : activeTab === 'vendor'
      ? filteredVendorSales
      : filteredCustomerSales;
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
          refreshVendorSales?.({ force: true }),
          refreshConfirmations?.({ force: true }),
        ]);
      } else {
        await Promise.all([
          refreshCustomerSales?.({ force: true }),
          refreshConfirmations?.({ force: true }),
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

  const handleViewVendorSaleDetails = async (s) => {
    const baseOrder = enrichVendorOrder(s);
    const id = baseOrder?.saleId || baseOrder?.id;
    activeDetailIdRef.current = `vendor:${id}`;
    setSelectedSale(baseOrder);
    if (id) {
      setIsLoadingSaleDetail(true);
      try {
        const detail = await fetchMiddlemanVendorSaleByIdApi(id);
        if (detail && activeDetailIdRef.current === `vendor:${id}`) {
          setSelectedSale((prev) =>
            prev ? enrichVendorOrder({ ...prev, ...detail }) : prev
          );
        }
      } finally {
        if (activeDetailIdRef.current === `vendor:${id}`) {
          setIsLoadingSaleDetail(false);
        }
      }
    }
  };

  const handleViewCustomerSaleDetails = async (s) => {
    const baseOrder = enrichCustomerOrder(s);
    const id = baseOrder?.saleId || baseOrder?.id;
    activeDetailIdRef.current = `customer:${id}`;
    setSelectedSale(baseOrder);
    if (id) {
      setIsLoadingSaleDetail(true);
      try {
        const detail = await fetchMiddlemanCustomerSaleByIdApi(id);
        if (detail && activeDetailIdRef.current === `customer:${id}`) {
          setSelectedSale((prev) =>
            prev ? enrichCustomerOrder({ ...prev, ...detail }) : prev
          );
        }
      } finally {
        if (activeDetailIdRef.current === `customer:${id}`) {
          setIsLoadingSaleDetail(false);
        }
      }
    }
  };

  // Keep open Order Details modal synchronized when underlying list refreshes
  const liveSelectedSale = useMemo(() => {
    if (!selectedSale) return null;
    const list = selectedSale.isCustomer ? enrichedCustomerOrders : enrichedVendorOrders;
    const latestFromList = list.find(
      (item) => item.saleId && item.saleId === selectedSale.saleId
    );
    if (!latestFromList) return selectedSale;
    const merged = { ...selectedSale, ...latestFromList };
    return selectedSale.isCustomer ? enrichCustomerOrder(merged) : enrichVendorOrder(merged);
  }, [selectedSale, enrichedCustomerOrders, enrichedVendorOrders, enrichCustomerOrder, enrichVendorOrder]);

  // Open Accept Confirmation Dialog (Pending orders only)
  const handlePromptAcceptOrder = (order) => {
    if (!order || actionInFlightRef.current || processingOrderId) return;
    const status = normalizeOrderDecisionStatus(order);
    if (status !== 'Pending') return;
    setAcceptError('');
    setAcceptingOrder(order);
  };

  // Confirm Accept Order -> Calls actual backend POST /api/v1/middleman/confirmations/{id}/verify
  const handleConfirmAcceptOrder = async () => {
    if (!acceptingOrder || actionInFlightRef.current || processingOrderId) return;
    const targetSaleId = acceptingOrder.saleId || acceptingOrder.id;
    const targetKey = acceptingOrder.confirmationCode || targetSaleId;
    if (!targetKey) {
      setAcceptError('Unable to determine order identifier for acceptance.');
      return;
    }

    actionInFlightRef.current = true;
    setProcessingOrderId(acceptingOrder.saleId);
    setAcceptError('');
    try {
      const res = await confirmTransaction(targetKey);
      if (!res?.success) {
        const errMsg = res?.message || 'Failed to accept order. Please try again.';
        setAcceptError(errMsg);
        toast.error(errMsg);
        return;
      }

      if (acceptingOrder.isCustomer) {
        await Promise.all([
          refreshCustomerSales?.({ force: true }),
          refreshConfirmations?.({ force: true }),
        ]);
      } else {
        await Promise.all([
          refreshVendorSales?.({ force: true }),
          refreshConfirmations?.({ force: true }),
        ]);
      }

      if (selectedSale && selectedSale.saleId === acceptingOrder.saleId) {
        setSelectedSale((prev) =>
          prev
            ? {
                ...prev,
                otpStatus: 'Confirmed',
                status: 'Completed',
                decisionStatus: 'Accepted',
              }
            : null
        );
      }

      toast.success(`Order ${acceptingOrder.saleId} accepted successfully.`);
      setAcceptingOrder(null);
    } catch (err) {
      const errMsg =
        err?.response?.data?.message ||
        err?.message ||
        'Unable to accept order. Please try again.';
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
    const status = normalizeOrderDecisionStatus(order);
    if (status !== 'Pending') return;
    setRejectReason('');
    setRejectError('');
    setRejectingOrder(order);
  };

  // Confirm Reject Order -> Calls actual backend POST /api/v1/middleman/confirmations/{id}/reject
  const handleConfirmRejectOrder = async (e) => {
    e.preventDefault();
    if (!rejectingOrder || actionInFlightRef.current || processingOrderId) return;

    const trimmedReason = rejectReason.trim();
    if (!trimmedReason) {
      setRejectError('A rejection reason is required before rejecting this order.');
      return;
    }
    if (trimmedReason.length > MAX_REJECTION_REASON_LENGTH) {
      setRejectError(`Rejection reason must be ${MAX_REJECTION_REASON_LENGTH} characters or fewer.`);
      return;
    }

    const targetSaleId = rejectingOrder.saleId || rejectingOrder.id;
    const targetKey = rejectingOrder.confirmationCode || targetSaleId;
    if (!targetKey) {
      setRejectError('Unable to determine order identifier for rejection.');
      return;
    }

    actionInFlightRef.current = true;
    setProcessingOrderId(rejectingOrder.saleId);
    setRejectError('');
    try {
      const res = await rejectTransaction(targetKey, trimmedReason);
      if (!res?.success) {
        const errMsg = res?.message || 'Failed to reject order. Please try again.';
        setRejectError(errMsg);
        toast.error(errMsg);
        return;
      }

      if (rejectingOrder.isCustomer) {
        await Promise.all([
          refreshCustomerSales?.({ force: true }),
          refreshConfirmations?.({ force: true }),
        ]);
      } else {
        await Promise.all([
          refreshVendorSales?.({ force: true }),
          refreshConfirmations?.({ force: true }),
        ]);
      }

      if (selectedSale && selectedSale.saleId === rejectingOrder.saleId) {
        setSelectedSale((prev) =>
          prev
            ? {
                ...prev,
                otpStatus: 'Rejected',
                status: 'Cancelled',
                decisionStatus: 'Rejected',
                rejectionReason: trimmedReason,
              }
            : null
        );
      }

      toast.success(`Order ${rejectingOrder.saleId} rejected.`);
      setRejectingOrder(null);
      setRejectReason('');
    } catch (err) {
      const errMsg =
        err?.response?.data?.message ||
        err?.message ||
        'Unable to reject order. Please try again.';
      setRejectError(errMsg);
      toast.error(errMsg);
    } finally {
      actionInFlightRef.current = false;
      setProcessingOrderId(null);
    }
  };

  return (
    <div className="space-y-5">
      <MiddlemanPageHeader
        title="Sales Order History"
        subtitle="Auditable records of farmer produce procurement, incoming & recorded vendor orders, and customer orders."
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
            {vendorSales.length}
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
            {customerSales.length}
          </span>
        </button>
      </div>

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
              options={['Confirmed', 'Pending', 'Draft', 'Rejected', 'Expired']}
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

      {/* Selected Section Table */}
      <SectionCard bodyClassName="p-0">
        {activeTab === 'farmer' ? (
          <PurchaseHistoryTable
            purchases={paginatedData}
            loading={Boolean(loadingStates?.purchases) && purchases.length === 0}
            onViewDetails={handleViewPurchaseDetails}
          />
        ) : activeTab === 'vendor' ? (
          <VendorSalesTable
            sales={paginatedData}
            loading={Boolean(loadingStates?.vendorSales) && vendorSales.length === 0}
            onViewDetails={handleViewVendorSaleDetails}
            onAcceptOrder={handlePromptAcceptOrder}
            onRejectOrder={handlePromptRejectOrder}
            processingOrderId={processingOrderId}
          />
        ) : (
          <CustomerSalesTable
            sales={paginatedData}
            loading={Boolean(loadingStates?.customerSales) && customerSales.length === 0}
            onViewDetails={handleViewCustomerSaleDetails}
            onAcceptOrder={handlePromptAcceptOrder}
            onRejectOrder={handlePromptRejectOrder}
            processingOrderId={processingOrderId}
          />
        )}

        <Pagination
          currentPage={currentPage}
          totalItems={totalItems}
          pageSize={pageSize}
          onPageChange={setCurrentPage}
        />
      </SectionCard>

      {/* Complete Purchase Detail Modal (Tab 1 Preserved Unchanged) */}
      {selectedPurchase && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
          <div className="w-full max-w-xl bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-6 space-y-4 max-h-[90vh] overflow-y-auto">
            {(() => {
              const total = Number(selectedPurchase.totalAmount) || 0;
              const paid = Number(selectedPurchase.paidAmount) || 0;
              const due =
                selectedPurchase.outstandingAmount !== undefined &&
                selectedPurchase.outstandingAmount !== null
                  ? Number(selectedPurchase.outstandingAmount)
                  : Math.max(0, total - paid);
              const payStatus =
                selectedPurchase.paymentStatus || calculatePaymentStatus(total, paid, due);
              const history = selectedPurchase.paymentHistory || [];

              return (
                <>
                  <div className="flex items-center justify-between pb-3 border-b border-[#E2E8F0]">
                    <div>
                      <div className="flex items-center gap-2">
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
                          {payStatus}
                        </span>
                      </div>
                      <p className="text-xs text-[#64748B]">
                        Procured on {formatDate(selectedPurchase.purchaseDate)}
                      </p>
                    </div>

                    <button
                      type="button"
                      onClick={() => setSelectedPurchase(null)}
                      className="text-[#94A3B8] hover:text-[#1F2937] cursor-pointer"
                    >
                      <X className="w-5 h-5" />
                    </button>
                  </div>

                  {/* 3-Card Financial Overview */}
                  <div className="grid grid-cols-3 gap-2.5">
                    <div className="p-3 bg-teal-50/50 rounded-xl border border-teal-100">
                      <span className="text-[11px] text-[#64748B] block">Total Amount</span>
                      <span className="text-base font-black text-[#0F766E]">
                        {formatINR(total)}
                      </span>
                    </div>
                    <div className="p-3 bg-emerald-50/50 rounded-xl border border-emerald-100">
                      <span className="text-[11px] text-emerald-700 block">Paid Settled</span>
                      <span className="text-base font-black text-emerald-700">
                        {formatINR(paid)}
                      </span>
                    </div>
                    <div className="p-3 bg-amber-50/50 rounded-xl border border-amber-100">
                      <span className="text-[11px] text-amber-700 block">Due Balance</span>
                      <span className="text-base font-black text-amber-700">
                        {formatINR(due)}
                      </span>
                    </div>
                  </div>

                  {/* Payment History Installments Table */}
                  {history.length > 0 && (
                    <div className="space-y-1.5 pt-1">
                      <span className="font-bold text-xs text-[#1F2937] block">
                        Payment Installments History ({history.length}):
                      </span>
                      <div className="max-h-32 overflow-y-auto rounded-xl border border-[#E2E8F0] bg-slate-50/50">
                        <table className="w-full text-left text-xs">
                          <thead className="bg-slate-100 text-[#64748B] border-b border-[#E2E8F0] text-[11px]">
                            <tr>
                              <th className="px-2.5 py-1">Receipt ID</th>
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

                  {/* Charges */}
                  <div className="p-3 bg-slate-50 rounded-xl space-y-1.5 text-xs">
                    <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                      Cost Composition
                    </span>
                    <div className="flex justify-between text-[#64748B]">
                      <span>Crop Subtotal:</span>
                      <span className="font-semibold text-[#1F2937]">
                        {formatINR(
                          selectedPurchase.subtotal ??
                            Number(selectedPurchase.quantity) * Number(selectedPurchase.rate)
                        )}
                      </span>
                    </div>
                    <div className="flex justify-between text-[#64748B]">
                      <span>Transport / Loading / Other Surcharges:</span>
                      <span className="font-semibold text-[#1F2937]">
                        {formatINR(
                          selectedPurchase.additionalCharges ??
                            (Number(selectedPurchase.transportation) || 0) +
                              (Number(selectedPurchase.loading) || 0) +
                              (Number(selectedPurchase.otherCharges) || 0)
                        )}
                      </span>
                    </div>
                    <div className="flex justify-between text-[#0F766E] font-medium pt-1 border-t border-slate-200">
                      <span>
                        Calculated Landed Cost per {selectedPurchase.unit || 'Quintal'}:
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

                  <div className="flex justify-end pt-2 border-t border-[#E2E8F0]">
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

      {/* Complete Vendor / Customer Order Details Modal (Section 4) */}
      {liveSelectedSale && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
          <div className="w-full max-w-2xl bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-5 sm:p-6 space-y-4 max-h-[88vh] overflow-y-auto">
            {(() => {
              const total = Number(liveSelectedSale.totalAmount ?? liveSelectedSale.finalAmount ?? 0);
              const received = Number(liveSelectedSale.paidAmount ?? 0);
              const due =
                liveSelectedSale.outstandingAmount !== undefined &&
                liveSelectedSale.outstandingAmount !== null
                  ? Number(liveSelectedSale.outstandingAmount)
                  : Math.max(0, total - received);
              const payStatus =
                liveSelectedSale.paymentStatus || calculatePaymentStatus(total, received, due);
              const history = liveSelectedSale.paymentHistory || [];
              const decisionStatus =
                liveSelectedSale.decisionStatus ||
                normalizeOrderDecisionStatus(liveSelectedSale);
              const isPending = decisionStatus === 'Pending';
              const isOrderBusy = Boolean(
                processingOrderId && processingOrderId === liveSelectedSale.saleId
              );
              const unitRate = Number(liveSelectedSale.rate ?? liveSelectedSale.price ?? 0);
              const subtotal = Number(
                liveSelectedSale.subtotal ??
                  Number(liveSelectedSale.quantity || 0) * unitRate
              );
              const surcharges = liveSelectedSale.isCustomer
                ? Number(liveSelectedSale.deliveryCharges || 0)
                : Number(liveSelectedSale.transportation || 0) +
                  Number(liveSelectedSale.otherCharges || 0);
              const deliveryAddress =
                liveSelectedSale.deliveryAddress ||
                liveSelectedSale.deliveryLocation ||
                '';
              const partyName = liveSelectedSale.isCustomer
                ? liveSelectedSale.customerName || 'Direct Customer'
                : liveSelectedSale.businessName ||
                  liveSelectedSale.vendorName ||
                  'Registered Vendor';
              const partyId = liveSelectedSale.isCustomer
                ? liveSelectedSale.customerId
                : liveSelectedSale.vendorId;

              return (
                <>
                  {/* Modal Header */}
                  <div className="flex items-start justify-between gap-3 pb-3.5 border-b border-[#E2E8F0]">
                    <div>
                      <div className="flex flex-wrap items-center gap-2">
                        <h3 className="text-base sm:text-lg font-bold text-[#1F2937]">
                          Order{' '}
                          <span className="font-mono text-[#0F766E]">
                            #{String(liveSelectedSale.saleId || '').replace(/^#/, '')}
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
                        <span>Order Date: {formatDate(liveSelectedSale.salesDate)}</span>
                        {liveSelectedSale.expectedDeliveryDate && (
                          <span>
                            &bull; Expected Delivery:{' '}
                            {formatDate(liveSelectedSale.expectedDeliveryDate)}
                          </span>
                        )}
                        {isLoadingSaleDetail && (
                          <span className="inline-flex items-center gap-1 text-[#0F766E]">
                            <Loader2 className="w-3 h-3 animate-spin" />
                            Syncing details...
                          </span>
                        )}
                      </p>
                    </div>

                    <button
                      type="button"
                      onClick={() => {
                        activeDetailIdRef.current = null;
                        setSelectedSale(null);
                      }}
                      className="p-1 rounded-lg text-[#94A3B8] hover:text-[#1F2937] hover:bg-slate-100 cursor-pointer"
                    >
                      <X className="w-5 h-5" />
                    </button>
                  </div>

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

                  {/* 3-Card Financial Overview */}
                  <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5">
                    <div className="p-3 bg-teal-50/50 rounded-xl border border-teal-100">
                      <span className="text-[11px] text-[#64748B] block">Total Amount</span>
                      <span className="text-base font-black text-[#0F766E] tabular-nums">
                        {formatINR(total)}
                      </span>
                    </div>
                    <div className="p-3 bg-emerald-50/50 rounded-xl border border-emerald-100">
                      <span className="text-[11px] text-emerald-700 block">Amount Received</span>
                      <span className="text-base font-black text-emerald-700 tabular-nums">
                        {formatINR(received)}
                      </span>
                    </div>
                    <div className="p-3 bg-amber-50/50 rounded-xl border border-amber-100">
                      <span className="text-[11px] text-amber-700 block">Due Balance</span>
                      <span className="text-base font-black text-amber-700 tabular-nums">
                        {formatINR(due)}
                      </span>
                    </div>
                  </div>

                  {/* Buyer (Vendor / Customer) & Product Details */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 text-xs">
                    <div className="p-3.5 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-1.5">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        {liveSelectedSale.isCustomer ? 'Customer Details' : 'Vendor Details'}
                      </span>
                      <div className="font-bold text-sm text-[#1F2937]">{partyName}</div>
                      {partyId && (
                        <div className="font-mono text-[11px] text-[#0F766E]">ID: {partyId}</div>
                      )}
                      {!liveSelectedSale.isCustomer && liveSelectedSale.ownerName && (
                        <div className="text-[#64748B]">
                          Contact: <strong className="text-[#1F2937]">{liveSelectedSale.ownerName}</strong>
                        </div>
                      )}
                      {liveSelectedSale.mobile && (
                        <div className="text-[#64748B] flex items-center gap-1.5">
                          <Phone className="w-3.5 h-3.5 text-[#0F766E] shrink-0" />
                          <span className="font-mono">{liveSelectedSale.mobile}</span>
                        </div>
                      )}
                      {deliveryAddress && (
                        <div className="text-[#64748B] flex items-start gap-1.5 pt-0.5">
                          <MapPin className="w-3.5 h-3.5 text-[#0F766E] shrink-0 mt-0.5" />
                          <span>{deliveryAddress}</span>
                        </div>
                      )}
                    </div>

                    <div className="p-3.5 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-1.5">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        Product &amp; Pricing Breakdown
                      </span>
                      <div className="font-bold text-sm text-[#1F2937]">
                        {liveSelectedSale.cropName || 'Agricultural Produce'}
                      </div>
                      <div className="text-[#64748B]">
                        Description:{' '}
                        <span className="font-medium text-[#1F2937]">
                          {liveSelectedSale.variety || 'Standard'} &bull;{' '}
                          {liveSelectedSale.qualityGrade || liveSelectedSale.quality || 'Grade A'}
                        </span>
                      </div>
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
                      <div className="flex justify-between text-[#64748B]">
                        <span>Product Subtotal:</span>
                        <span className="font-semibold text-[#1F2937] tabular-nums">
                          {formatINR(subtotal)}
                        </span>
                      </div>
                      {surcharges > 0 && (
                        <div className="flex justify-between text-[#64748B]">
                          <span>
                            {liveSelectedSale.isCustomer
                              ? 'Delivery Charges:'
                              : 'Transport & Other Charges:'}
                          </span>
                          <span className="font-semibold text-[#1F2937] tabular-nums">
                            {formatINR(surcharges)}
                          </span>
                        </div>
                      )}
                    </div>
                  </div>

                  {/* Payment Metadata & Receipts History */}
                  <div className="p-3 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-2 text-xs">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider text-[10px]">
                        Payment &amp; Verification Information
                      </span>
                      <div className="flex items-center gap-2 text-[11px] text-[#64748B]">
                        <span>OTP Verification: <strong>{liveSelectedSale.otpStatus || 'Pending'}</strong></span>
                        {liveSelectedSale.expectedPaymentDate && (
                          <span>
                            &bull; Expected Payment:{' '}
                            <strong>{formatDate(liveSelectedSale.expectedPaymentDate)}</strong>
                          </span>
                        )}
                      </div>
                    </div>

                    {history.length > 0 && (
                      <div className="max-h-32 overflow-y-auto rounded-lg border border-[#E2E8F0] bg-white">
                        <table className="w-full text-left text-xs">
                          <thead className="bg-[#CCFBF1]/40 text-[#0F766E] border-b border-[#E2E8F0] text-[11px]">
                            <tr>
                              <th className="px-2.5 py-1.5">Receipt ID</th>
                              <th className="px-2.5 py-1.5">Date</th>
                              <th className="px-2.5 py-1.5">Mode</th>
                              <th className="px-2.5 py-1.5 text-right">Amount Received</th>
                              <th className="px-2.5 py-1.5 text-right">Balance After</th>
                            </tr>
                          </thead>
                          <tbody className="divide-y divide-[#E2E8F0]">
                            {history.map((h, idx) => (
                              <tr key={h.id || idx}>
                                <td className="px-2.5 py-1.5 font-mono text-[#0F766E] font-bold">
                                  {h.paymentCode || `PAY-${idx + 1}`}
                                </td>
                                <td className="px-2.5 py-1.5 whitespace-nowrap">
                                  {String(h.paymentDate || h.createdAt || '').slice(0, 10)}
                                </td>
                                <td className="px-2.5 py-1.5">{h.paymentMode || 'NEFT'}</td>
                                <td className="px-2.5 py-1.5 text-right font-bold text-emerald-600 tabular-nums">
                                  {formatINR(h.paymentAmount || h.amount)}
                                </td>
                                <td className="px-2.5 py-1.5 text-right font-medium text-slate-700 tabular-nums">
                                  {formatINR(h.balanceAfter)}
                                </td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    )}
                  </div>

                  {/* Order Notes & Reference Documents */}
                  {(liveSelectedSale.cleanNotes ||
                    liveSelectedSale.allocatedStockId ||
                    (Array.isArray(liveSelectedSale.documents) &&
                      liveSelectedSale.documents.length > 0)) && (
                    <div className="p-3 bg-slate-50 rounded-xl border border-[#E2E8F0]/70 space-y-1.5 text-xs">
                      <span className="font-bold text-[#64748B] uppercase tracking-wider block text-[10px]">
                        Order Notes &amp; References
                      </span>
                      {liveSelectedSale.cleanNotes && (
                        <p className="text-[#1F2937] leading-relaxed">
                          {liveSelectedSale.cleanNotes}
                        </p>
                      )}
                      {liveSelectedSale.allocatedStockId && (
                        <div className="text-[11px] text-[#64748B] flex items-center gap-1.5">
                          <FileText className="w-3.5 h-3.5 text-[#0F766E]" />
                          <span>
                            Allocated Stock Batch:{' '}
                            <strong className="font-mono text-[#1F2937]">
                              {liveSelectedSale.allocatedStockId}
                            </strong>
                          </span>
                        </div>
                      )}
                    </div>
                  )}

                  {/* Footer Actions: Accept / Reject for Pending orders; locked status for Accepted/Rejected */}
                  <div className="flex flex-wrap items-center justify-between gap-2.5 pt-3 border-t border-[#E2E8F0]">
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
                        onClick={() => {
                          activeDetailIdRef.current = null;
                          setSelectedSale(null);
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
        </div>
      )}

      {/* Accept Order Confirmation Modal (Section 5) */}
      {acceptingOrder && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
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
                    Order <span className="font-mono font-bold text-[#0F766E]">{acceptingOrder.saleId}</span> &bull; Source: {acceptingOrder.orderSource}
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
                    : acceptingOrder.businessName || acceptingOrder.vendorName || 'Registered Vendor'}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Product &amp; Quantity:</span>
                <span className="font-semibold text-[#1F2937]">
                  {acceptingOrder.cropName} &mdash;{' '}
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
              Are you sure you want to accept this pending order? Once confirmed by the server, the order will be marked as <strong>Accepted</strong> and further accept/reject decisions will be locked.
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
                {processingOrderId === acceptingOrder.saleId ? (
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
        </div>
      )}

      {/* Reject Order with Reason & Confirmation Modal (Section 6) */}
      {rejectingOrder && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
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
                    Reject Order &bull; {rejectingOrder.saleId}
                  </h3>
                  <p className="text-xs text-[#64748B]">
                    Provide a rejection reason and confirm your decision.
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
                    : rejectingOrder.businessName || rejectingOrder.vendorName || 'Registered Vendor'}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Product &amp; Quantity:</span>
                <span className="font-semibold text-[#1F2937]">
                  {rejectingOrder.cropName} &mdash;{' '}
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
                disabled={Boolean(processingOrderId) || !rejectReason.trim()}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-rose-600 hover:bg-rose-700 text-white disabled:opacity-50 shadow-xs cursor-pointer"
              >
                {processingOrderId === rejectingOrder.saleId ? (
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
        </div>
      )}
    </div>
  );
};

export default SalesHistoryPage;
