import { useState, useMemo, useEffect, useCallback } from 'react';
import { Eye } from 'lucide-react';
import { useFarmer } from '../context/FarmerContext';
import DataTable from '../components/DataTable';
import { formatCurrency, formatDate, buyerCategoryStyles } from '../utils/farmerHelpers';
import CentralizedTransactionsPanel from '../../../components/shared/transactions/CentralizedTransactionsPanel';
import {
  acceptFarmerOrder,
  rejectFarmerOrder,
  getFarmerOrders,
  getFarmerVendorOrders,
  getFarmerMiddlemanOrders,
  getFarmerCustomerOrders,
} from '../../../services/farmerOrdersService';

function MySales({ initialCategory = 'All' }) {
  const {
    sales,
    salesSummary,
    isSalesLoading,
    salesError,
    refreshSales,
    searchQuery,
    setSelectedTransaction,
    refreshOtpRequests,
    salesSyncVersion,
    navigateTo,
  } = useFarmer();

  // Filters
  const [categoryFilter, setCategoryFilter] = useState(initialCategory);
  const [cropFilter, setCropFilter] = useState('All');
  const [statusFilter, setStatusFilter] = useState('All');
  const [otpFilter, setOtpFilter] = useState('All');
  const [paymentFilter, setPaymentFilter] = useState('All');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [kpiFilter, setKpiFilter] = useState('all');
  const [currentPage, setCurrentPage] = useState(1);
  const [busyOrderId, setBusyOrderId] = useState(null);
  const [acceptModalOrder, setAcceptModalOrder] = useState(null);
  const [rejectModalOrder, setRejectModalOrder] = useState(null);
  const [rejectReason, setRejectReason] = useState('');
  const [rejectReasonError, setRejectReasonError] = useState('');
  const [actionFeedback, setActionFeedback] = useState(null);
  const [categoryOrders, setCategoryOrders] = useState(null);
  const [isOrdersLoading, setIsOrdersLoading] = useState(false);
  const [viewMode, setViewMode] = useState('orders'); // 'orders' | 'centralized'
  const pageSize = 6;

  const fetchCategoryOrders = useCallback(async () => {
    setIsOrdersLoading(true);
    try {
      const fetcher =
        initialCategory === 'Vendor'
          ? getFarmerVendorOrders
          : initialCategory === 'Middleman'
            ? getFarmerMiddlemanOrders
            : initialCategory === 'Customer'
              ? getFarmerCustomerOrders
              : getFarmerOrders;
      const data = await fetcher();
      const items = Array.isArray(data) ? data : Array.isArray(data?.items) ? data.items : [];
      const normalized = items.map((o) => {
        const orderCode = o.salesId || o.orderId || o.orderCode || o.saleCode || String(o.id || '');
        return {
          ...o,
          id: orderCode,
          rawId: o.id,
          orderId: orderCode,
          salesId: o.salesId || orderCode,
          transactionId: orderCode,
          date: o.orderDate || o.date,
          buyerName: o.buyerName || o.customerName || o.vendorName || o.middlemanName || o.businessName || '—',
          buyerMobile: o.mobileNumber || o.buyerMobile || '',
          buyerCategory: o.buyerCategory || o.orderCategory || o.orderType || (initialCategory !== 'All' ? initialCategory : 'Buyer'),
          cropName: o.cropName || o.product || o.productName || '—',
          quantity: o.quantity ?? 0,
          unit: o.unit || 'qtl',
          rate: o.price ?? o.unitPrice ?? o.rate ?? 0,
          subtotal: o.subtotal ?? o.farmerPayable ?? o.totalAmount ?? 0,
          farmerPayable: o.farmerPayable ?? o.subtotal ?? o.totalAmount ?? 0,
          totalAmount: o.farmerPayable ?? o.subtotal ?? o.totalAmount ?? 0,
          amountReceived: o.amountReceived ?? o.verifiedPaidAmount ?? 0,
          verifiedPaidAmount: o.verifiedPaidAmount ?? o.amountReceived ?? 0,
          remainingBalance: o.remainingBalance ?? Math.max(0, Number(o.farmerPayable ?? o.totalAmount ?? 0) - Number(o.verifiedPaidAmount ?? o.amountReceived ?? 0)),
          transactionStatus: o.orderStatus || o.transactionStatus || 'New',
          orderStatus: o.orderStatus || o.transactionStatus || 'New',
          otpStatus: o.otpStatus || 'Pending',
          paymentStatus: o.paymentStatus || 'Pending',
          utrNumber: o.utrNumber || o.transactionReference || o.utr || '',
          expectedPaymentDate: o.expectedDeliveryDate || o.expectedPaymentDate,
        };
      });
      setCategoryOrders(normalized);
    } catch {
      setCategoryOrders(null);
    } finally {
      setIsOrdersLoading(false);
    }
  }, [initialCategory]);

  useEffect(() => {
    fetchCategoryOrders();
  }, [fetchCategoryOrders, salesSyncVersion]);

  const activeSalesList = useMemo(() => {
    return categoryOrders !== null ? categoryOrders : sales || [];
  }, [categoryOrders, sales]);

  const categoryCounts = useMemo(() => {
    const list = activeSalesList;
    return {
      All: list.length,
      Vendor: list.filter((s) => s.buyerCategory === 'Vendor').length,
      Middleman: list.filter((s) => s.buyerCategory === 'Middleman').length,
      Customer: list.filter((s) => s.buyerCategory === 'Customer').length,
      Completed: list.filter((s) => ['Accepted', 'Confirmed', 'Completed', 'Delivered'].includes(s.orderStatus || s.transactionStatus)).length,
    };
  }, [activeSalesList]);

  const runTableAction = async (orderId, fn, successMessage) => {
    if (busyOrderId) return false;
    setBusyOrderId(orderId);
    setActionFeedback(null);
    try {
      await fn();
      await Promise.allSettled([
        fetchCategoryOrders(),
        refreshSales?.(),
        refreshOtpRequests?.(),
      ]);
      if (successMessage) {
        setActionFeedback({ type: 'success', text: successMessage });
      }
      return true;
    } catch (err) {
      const apiMsg = err?.response?.data?.message || err?.message || 'Failed to update order.';
      setActionFeedback({ type: 'error', text: apiMsg });
      return false;
    } finally {
      setBusyOrderId(null);
    }
  };

  useEffect(() => {
    setCategoryFilter(initialCategory);
    setCurrentPage(1);
  }, [initialCategory]);

  // Unique crops for filter
  const uniqueCrops = useMemo(() => {
    return Array.from(new Set(activeSalesList.map((s) => s.cropName).filter(Boolean)));
  }, [activeSalesList]);

  const STATUS_TABS = [
    'All',
    'New',
    'Accepted',
    'Confirmed',
    'Processing',
    'Packed',
    'Shipped',
    'Delivered',
    'Completed',
    'Rejected',
    'Cancelled',
  ];

  const categoryScopedSales = useMemo(() => {
    const list = activeSalesList;
    if (categoryFilter === 'All') return list;
    return list.filter((s) => s.buyerCategory === categoryFilter);
  }, [activeSalesList, categoryFilter]);

  const statusCounts = useMemo(() => {
    const counts = { All: categoryScopedSales.length };
    STATUS_TABS.slice(1).forEach((st) => {
      counts[st] = categoryScopedSales.filter((item) => {
        const s = String(item.orderStatus || item.transactionStatus || '').trim().toLowerCase();
        if (st === 'New') return s === 'new' || s === 'pending' || s === 'pending confirmation';
        return s === st.toLowerCase();
      }).length;
    });
    return counts;
  }, [categoryScopedSales]);

  // Filtered sales
  const filteredSales = useMemo(() => {
    return categoryScopedSales.filter((item) => {
      const q = String(searchQuery || '').trim().toLowerCase();
      const matchSearch =
        !q ||
        (item.id && String(item.id).toLowerCase().includes(q)) ||
        (item.transactionId && String(item.transactionId).toLowerCase().includes(q)) ||
        (item.cropName && item.cropName.toLowerCase().includes(q)) ||
        (item.buyerName && item.buyerName.toLowerCase().includes(q)) ||
        (item.buyerMobile && item.buyerMobile.includes(q));

      const matchCrop = cropFilter === 'All' || item.cropName === cropFilter;

      const rawStatus = String(item.orderStatus || item.transactionStatus || '').trim().toLowerCase();
      const matchStatus =
        statusFilter === 'All' ||
        (statusFilter === 'New'
          ? ['new', 'pending', 'pending confirmation'].includes(rawStatus)
          : rawStatus === statusFilter.toLowerCase());

      const matchOtp =
        otpFilter === 'All' || item.otpStatus === otpFilter;

      const matchPayment =
        paymentFilter === 'All' || item.paymentStatus === paymentFilter;

      const rawDate = item.date || item.orderDate;
      const itemDateStr = rawDate ? String(rawDate).slice(0, 10) : '';
      const matchDateFrom = !dateFrom || (itemDateStr && itemDateStr >= dateFrom);
      const matchDateTo = !dateTo || (itemDateStr && itemDateStr <= dateTo);

      const stLower = rawStatus;
      const matchKpi =
        kpiFilter === 'all' ||
        (kpiFilter === 'dispatched' &&
          Number(item.quantity || 0) > 0 &&
          !['cancelled', 'rejected'].includes(stLower)) ||
        (kpiFilter === 'revenue' &&
          ['accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed'].includes(stLower)) ||
        (kpiFilter === 'pendingOtp' &&
          ['new', 'pending', 'pending confirmation', 'pending otp confirmation'].includes(stLower)) ||
        (kpiFilter === 'completed' && ['confirmed', 'completed', 'delivered'].includes(stLower));

      return matchSearch && matchCrop && matchStatus && matchOtp && matchPayment && matchDateFrom && matchDateTo && matchKpi;
    });
  }, [categoryScopedSales, searchQuery, cropFilter, statusFilter, otpFilter, paymentFilter, dateFrom, dateTo, kpiFilter]);

  const totalPages = Math.max(1, Math.ceil(filteredSales.length / pageSize));
  const paginatedSales = useMemo(() => {
    const start = (currentPage - 1) * pageSize;
    return filteredSales.slice(start, start + pageSize);
  }, [filteredSales, currentPage]);

  useEffect(() => {
    setCurrentPage(1);
  }, [searchQuery, categoryFilter, cropFilter, statusFilter, otpFilter]);

  // Summary Metrics (computed from categoryScopedSales so KPI card totals stay stable when filtering)
  const totalVolume = useMemo(
    () => salesSummary?.totalVolume ?? categoryScopedSales.reduce((acc, s) => acc + (Number(s.quantity) || 0), 0),
    [categoryScopedSales, salesSummary]
  );
  const totalTurnover = useMemo(
    () =>
      salesSummary?.totalTurnover ??
      categoryScopedSales
        .filter((s) => ['Accepted', 'Confirmed', 'Processing', 'Packed', 'Shipped', 'Delivered', 'Completed'].includes(s.orderStatus || s.transactionStatus))
        .reduce((acc, s) => acc + (Number(s.totalAmount) || 0), 0),
    [categoryScopedSales, salesSummary]
  );
  const pendingCount = useMemo(
    () =>
      salesSummary?.pendingCount ??
      categoryScopedSales.filter((s) => ['New', 'Pending', 'Pending Confirmation', 'Pending OTP Confirmation'].includes(s.orderStatus || s.transactionStatus)).length,
    [categoryScopedSales, salesSummary]
  );

  const columns = [
    {
      key: 'id',
      label: 'Transaction ID',
      render: (val, row) => (
        <span
          style={{ fontWeight: 700, color: 'var(--farmer-primary)', cursor: 'pointer' }}
          onClick={() => setSelectedTransaction(row)}
          title="Click to view details"
        >
          {val}
        </span>
      ),
    },
    {
      key: 'date',
      label: 'Date',
      render: (val) => formatDate(val),
    },
    {
      key: 'buyerName',
      label: 'Buyer Name & Phone',
      render: (val, row) => (
        <div>
          <strong style={{ fontSize: '0.92rem' }}>{val}</strong>
          <small style={{ display: 'block', color: 'var(--farmer-secondary)' }}>
            {row.buyerMobile}
          </small>
        </div>
      ),
    },
    {
      key: 'buyerCategory',
      label: 'Buyer Category',
      render: (val) => {
        const style = buyerCategoryStyles[val] || { bg: '#F1F5F9', color: '#475569' };
        return (
          <span
            className="buyer-badge"
            style={{ backgroundColor: style.bg, color: style.color }}
          >
            {val}
          </span>
        );
      },
    },
    {
      key: 'cropName',
      label: 'Crop & Qty',
      render: (val, row) => (
        <div>
          <strong>{val}</strong>
          <div style={{ fontSize: '0.82rem', color: 'var(--farmer-secondary)' }}>
            {row.quantity} {row.unit}
          </div>
        </div>
      ),
    },
    {
      key: 'rate',
      label: 'Rate',
      render: (val, row) => `${formatCurrency(val)} / ${row.unit}`,
    },
    {
      key: 'totalAmount',
      label: initialCategory === 'Middleman' || initialCategory === 'Vendor' ? 'Farmer Payable' : 'Total Amount',
      render: (val, row) => {
        const payable = Number(row.farmerPayable ?? val ?? 0);
        const paid = Number(row.verifiedPaidAmount ?? row.amountReceived ?? 0);
        const rem = Number(row.remainingBalance ?? Math.max(0, payable - paid));
        return (
          <div>
            <strong style={{ color: 'var(--farmer-primary)', fontSize: '1rem' }}>
              {formatCurrency(payable)}
            </strong>
            {(row.buyerCategory === 'Middleman' || row.buyerCategory === 'Vendor') && (
              <div style={{ fontSize: '0.72rem', color: 'var(--farmer-secondary)', whiteSpace: 'nowrap' }}>
                Paid: {formatCurrency(paid)} &bull; Rem: {formatCurrency(rem)}
              </div>
            )}
          </div>
        );
      },
    },
    {
      key: 'transactionStatus',
      label: 'Confirmation Status',
      badge: 'transactionStatus',
    },
    {
      key: 'otpStatus',
      label: 'OTP Status',
      badge: 'otpStatus',
    },
    {
      key: 'expectedPaymentDate',
      label: 'Expected Payment',
      render: (val) => (
        <span style={{ fontSize: '0.86rem', whiteSpace: 'nowrap' }}>
          {formatDate(val)}
        </span>
      ),
    },
    {
      key: 'utrNumber',
      label: 'UTR Number',
      render: (val, row) => {
        const utr = val || row.transactionReference || row.utr;
        return (
          <span style={{ fontSize: '0.82rem', fontFamily: 'monospace', color: utr ? 'var(--farmer-text)' : 'var(--farmer-secondary)', whiteSpace: 'nowrap' }}>
            {utr || 'N/A'}
          </span>
        );
      },
    },
    {
      key: 'paymentStatus',
      label: 'Payment Status',
      render: (val) => {
        const raw = String(val || 'Pending').trim();
        const norm = raw.toLowerCase();
        const isPaid = norm === 'paid' || norm === 'settled';
        const isPartial = norm === 'partial' || norm === 'partially paid';
        const isUnpaid = norm === 'unpaid' || norm === 'overdue';
        const label = isPaid ? 'Paid' : isPartial ? 'Partial' : isUnpaid ? 'Unpaid' : 'Pending';
        const badgeStyle = isPaid
          ? { background: '#dcfce7', color: '#15803d', border: '1px solid #bbf7d0' }
          : isPartial
            ? { background: '#ffedd5', color: '#c2410c', border: '1px solid #fed7aa' }
            : isUnpaid
              ? { background: '#fee2e2', color: '#b91c1c', border: '1px solid #fecaca' }
              : { background: '#f1f5f9', color: '#475569', border: '1px solid #e2e8f0' };
        return (
          <span
            style={{
              ...badgeStyle,
              display: 'inline-block',
              padding: '2px 10px',
              borderRadius: '9999px',
              fontSize: '0.75rem',
              fontWeight: 700,
              whiteSpace: 'nowrap',
            }}
          >
            {label}
          </span>
        );
      },
    },
    {
      key: 'action',
      label: 'Actions',
      align: 'center',
      minWidth: 300,
      headerStyle: { textAlign: 'center', minWidth: 300 },
      cellStyle: { minWidth: 300, textAlign: 'center' },
      render: (_, row) => {
        const buyerCat = String(row.buyerCategory || '').trim().toLowerCase();
        const isCustomerOrder = buyerCat === 'customer';
        const orderId = row.salesId || row.transactionId || row.orderId || row.id;
        const status = row.orderStatus || row.transactionStatus || 'New';
        const norm = String(status).trim().toLowerCase();
        const isPendingDecision = ['new', 'pending', 'pending confirmation', 'pending otp confirmation'].includes(norm);
        const canAcceptReject = isPendingDecision || (norm === 'confirmed' && isCustomerOrder);
        const isAcceptedState =
          ['accepted', 'processing', 'packed', 'shipped', 'delivered', 'completed'].includes(norm) ||
          (norm === 'confirmed' && !isCustomerOrder);
        const isBusy = busyOrderId === orderId;

        return (
          <div className="flex items-center justify-between flex-nowrap gap-2 whitespace-nowrap w-[280px] mx-auto">
            <div className="flex-1 flex items-center justify-end gap-2 min-w-0">
              {canAcceptReject ? (
                <>
                  <button
                    type="button"
                    disabled={Boolean(busyOrderId)}
                    title="Accept Order (No OTP Required)"
                    onClick={() => setAcceptModalOrder(row)}
                    className="h-[34px] px-3.5 rounded-full bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-semibold inline-flex items-center justify-center whitespace-nowrap shrink-0 disabled:opacity-50 cursor-pointer"
                  >
                    {isBusy ? 'Processing...' : '✓ Accept'}
                  </button>
                  <button
                    type="button"
                    disabled={Boolean(busyOrderId)}
                    onClick={() => {
                      setRejectModalOrder(row);
                      setRejectReason('');
                      setRejectReasonError('');
                    }}
                    className="h-[34px] px-3.5 rounded-full bg-[#FEF2F2] hover:bg-[#FEE2E2] text-[#DC2626] border border-[#FECACA] text-xs font-semibold inline-flex items-center justify-center whitespace-nowrap shrink-0 disabled:opacity-50 cursor-pointer"
                  >
                    ✕ Reject
                  </button>
                </>
              ) : isAcceptedState ? (
                <button
                  type="button"
                  disabled
                  className="h-[34px] px-3.5 rounded-full bg-emerald-50 text-[#15803D] border border-emerald-200 text-xs font-semibold inline-flex items-center justify-center whitespace-nowrap shrink-0 cursor-default"
                  title="Order Accepted"
                >
                  ✓ Accepted
                </button>
              ) : null}
            </div>

            <button
              type="button"
              onClick={() => setSelectedTransaction(row)}
              className="h-[34px] px-3.5 rounded-full bg-white hover:bg-slate-50 text-[#0F766E] border border-[#CBD5E1] text-xs font-semibold inline-flex items-center justify-center gap-1.5 whitespace-nowrap shrink-0 cursor-pointer"
            >
              <Eye className="w-3.5 h-3.5 text-[#0F766E]" />
              <span>Details</span>
            </button>
          </div>
        );
      },
    },
  ];

  return (
    <div>
      {/* Page Header */}
      <div className="farmer-page-header">
        <div className="farmer-header-titles">
          <h2>My Sales Orders & Transactions</h2>
        </div>

        <div className="farmer-header-actions">
          <button
            type="button"
            className={`farmer-btn ${viewMode === 'orders' ? 'farmer-btn-primary' : 'farmer-btn-outline'}`}
            onClick={() => setViewMode('orders')}
          >
            Sales &amp; Order List
          </button>
          <button
            type="button"
            className={`farmer-btn ${viewMode === 'centralized' ? 'farmer-btn-primary' : 'farmer-btn-outline'}`}
            onClick={() => setViewMode('centralized')}
          >
            Centralized Sync View (In &amp; Out)
          </button>

          {/* Refresh / Sync with Backend */}
          <button
            type="button"
            className="farmer-btn farmer-btn-outline"
            onClick={() => {
              fetchCategoryOrders();
              refreshSales?.();
            }}
            disabled={isSalesLoading || isOrdersLoading}
            title="Sync sales with server"
          >
            {isSalesLoading || isOrdersLoading ? '⏳ Syncing...' : '🔄 Sync'}
          </button>

          <button
            type="button"
            className="farmer-btn farmer-btn-primary"
            onClick={() => navigateTo('sell')}
          >
            ➕ New Sale Order
          </button>
        </div>
      </div>

      {/* Action Feedback Banner */}
      {actionFeedback && (
        <div
          style={{
            padding: '12px 18px',
            marginBottom: 16,
            borderRadius: 10,
            background: actionFeedback.type === 'error' ? '#FEF2F2' : '#ECFDF5',
            border: actionFeedback.type === 'error' ? '1px solid #FCA5A5' : '1px solid #6EE7B7',
            color: actionFeedback.type === 'error' ? '#991B1B' : '#065F46',
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            fontSize: '0.88rem',
          }}
        >
          <span>{actionFeedback.type === 'error' ? '⚠️' : '✅'} {actionFeedback.text}</span>
          <button
            type="button"
            onClick={() => setActionFeedback(null)}
            style={{ fontWeight: 700, cursor: 'pointer', background: 'transparent', border: 'none' }}
          >
            ✕
          </button>
        </div>
      )}

      {/* Sync Error Banner if any */}
      {salesError && (
        <div
          style={{
            padding: '12px 18px',
            marginBottom: 20,
            borderRadius: 10,
            background: '#FEF2F2',
            border: '1px solid #FCA5A5',
            color: '#991B1B',
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            fontSize: '0.88rem',
          }}
        >
          <span>⚠️ {salesError}</span>
          <button
            type="button"
            className="farmer-btn farmer-btn-outline farmer-btn-sm"
            onClick={() => refreshSales && refreshSales()}
            disabled={isSalesLoading}
          >
            🔄 Retry Sync
          </button>
        </div>
      )}

      {viewMode === 'centralized' ? (
        <div className="farmer-card" style={{ padding: '20px' }}>
          <CentralizedTransactionsPanel
            portal="Farmer"
            refreshTrigger={salesSyncVersion}
            onAcceptOrder={(row) =>
              setAcceptModalOrder({
                ...row,
                id: row.transactionId,
                salesId: row.transactionId,
                transactionId: row.transactionId,
                orderId: row.orderReference || row.transactionId,
                buyerCategory: row.senderRole,
                buyerName: row.senderName,
                cropName: row.productName,
              })
            }
            onRejectOrder={(row) => {
              setRejectModalOrder({
                ...row,
                id: row.transactionId,
                salesId: row.transactionId,
                transactionId: row.transactionId,
                orderId: row.orderReference || row.transactionId,
                buyerCategory: row.senderRole,
                buyerName: row.senderName,
                cropName: row.productName,
              });
              setRejectReason('');
              setRejectReasonError('');
            }}
          />
        </div>
      ) : (
        <>
      {/* Summary KPI Strip (Single Row of 5 on Desktop - Clickable to Filter Table) */}
      <div className="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-5 gap-3 mb-5 items-stretch">
        {[
          {
            key: 'all',
            title: 'TOTAL ORDERS',
            value: `${categoryScopedSales.length} Transactions`,
            sub: 'Across all buyer categories',
          },
          {
            key: 'dispatched',
            title: 'QUANTITY DISPATCHED',
            value: `${totalVolume} qtl`,
            sub: 'Total produce traded',
          },
          {
            key: 'revenue',
            title: 'CONFIRMED REVENUE',
            value: formatCurrency(totalTurnover),
            sub: 'Verified transactions',
          },
          {
            key: 'pendingOtp',
            title: 'PENDING OTP CONFIRMATION',
            value: `${pendingCount} Orders`,
            sub: 'Stock reserved',
          },
          {
            key: 'completed',
            title: 'COMPLETED / CONFIRMED',
            value: `${categoryCounts.Completed} Orders`,
            sub: 'Verified & fulfilled',
          },
        ].map((card) => {
          const isSelected = kpiFilter === card.key && (card.key !== 'all' || (statusFilter === 'All' && otpFilter === 'All'));
          return (
            <button
              key={card.key}
              type="button"
              onClick={() => {
                if (card.key === 'all') {
                  setKpiFilter('all');
                  setStatusFilter('All');
                  setOtpFilter('All');
                } else {
                  setKpiFilter((prev) => (prev === card.key ? 'all' : card.key));
                }
                setCurrentPage(1);
              }}
              className={`text-left bg-white rounded-2xl border p-3.5 shadow-sm min-w-0 h-full flex flex-col justify-between transition-all cursor-pointer ${
                isSelected
                  ? 'border-[#0F766E] ring-2 ring-[#0F766E]/25 bg-[#F0FDFA]/40'
                  : 'border-slate-200/80 hover:border-[#0F766E]/50 hover:shadow-md'
              }`}
            >
              <span className="block text-[11px] font-semibold tracking-wider text-[#64748B] uppercase truncate w-full">
                {card.title}
              </span>
              <div className="text-lg font-bold text-[#0F766E] mt-1.5 mb-2 truncate w-full">
                {card.value}
              </div>
              <div className="pt-2 border-t border-slate-100 text-[11px] text-[#64748B] truncate w-full">
                {card.sub}
              </div>
            </button>
          );
        })}
      </div>

      {/* Order Status Tabs (All, New, Confirmed, Processing, Packed, Shipped, Delivered, Completed, Cancelled) */}
      <div className="flex items-center gap-2 flex-wrap mb-4">
        {STATUS_TABS.map((tab) => {
          const isActive = statusFilter === tab;
          return (
            <button
              key={tab}
              type="button"
              onClick={() => setStatusFilter(tab)}
              className={`px-3.5 py-1.5 rounded-full text-xs font-semibold inline-flex items-center gap-1.5 transition-all cursor-pointer border ${
                isActive
                  ? 'bg-[#0F766E] text-white border-[#0F766E]'
                  : 'bg-white text-slate-600 border-slate-200 hover:bg-slate-50'
              }`}
            >
              <span>{tab}</span>
              <span
                className={`px-1.5 py-0.5 rounded-full text-[11px] font-bold ${
                  isActive ? 'bg-white/20 text-white' : 'bg-slate-100 text-slate-600'
                }`}
              >
                {statusCounts[tab] ?? 0}
              </span>
            </button>
          );
        })}
      </div>

      {/* Filters Strip */}
      <div
        className="farmer-card"
        style={{
          padding: '16px 20px',
          marginBottom: 20,
          display: 'flex',
          flexDirection: 'column',
          gap: 12,
        }}
      >
        {/* Row 1: Buyer, Crop, Confirmation, OTP, Payment, Clear Filters */}
        <div className="flex flex-wrap xl:flex-nowrap items-center gap-2.5 w-full">
          {initialCategory === 'All' && (
            <div style={{ display: 'flex', alignItems: 'center', gap: 5, minWidth: 0 }}>
              <span style={{ fontSize: '0.78rem', fontWeight: 600, color: 'var(--farmer-secondary)', whiteSpace: 'nowrap' }}>
                Buyer:
              </span>
              <select
                value={categoryFilter}
                onChange={(e) => setCategoryFilter(e.target.value)}
                className="h-8"
                style={{
                  padding: '0 8px',
                  borderRadius: 8,
                  border: '1px solid var(--farmer-border)',
                  background: '#FFFFFF',
                  fontSize: '0.8rem',
                }}
              >
                <option value="All">All Categories</option>
                <option value="Middleman">Middleman / Mandi</option>
                <option value="Vendor">Processing Vendor</option>
                <option value="Customer">Direct Consumer</option>
              </select>
            </div>
          )}

          <div style={{ display: 'flex', alignItems: 'center', gap: 5, minWidth: 0 }}>
            <span style={{ fontSize: '0.78rem', fontWeight: 600, color: 'var(--farmer-secondary)', whiteSpace: 'nowrap' }}>
              Crop:
            </span>
              <select
                value={cropFilter}
                onChange={(e) => setCropFilter(e.target.value)}
                className="h-8"
                style={{
                  padding: '0 8px',
                  borderRadius: 8,
                  border: '1px solid var(--farmer-border)',
                  background: '#FFFFFF',
                  fontSize: '0.8rem',
                }}
              >
              <option value="All">All Crops</option>
              {uniqueCrops.map((c) => (
                <option key={c} value={c}>
                  {c}
                </option>
              ))}
            </select>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 5, minWidth: 0 }}>
            <span style={{ fontSize: '0.78rem', fontWeight: 600, color: 'var(--farmer-secondary)', whiteSpace: 'nowrap' }}>
              Confirmation:
            </span>
              <select
                value={statusFilter}
                onChange={(e) => setStatusFilter(e.target.value)}
                className="h-8"
                style={{
                  padding: '0 8px',
                  borderRadius: 8,
                  border: '1px solid var(--farmer-border)',
                  background: '#FFFFFF',
                  fontSize: '0.8rem',
                }}
              >
              <option value="All">All Statuses</option>
              <option value="New">New</option>
              <option value="Accepted">Accepted</option>
              <option value="Confirmed">Confirmed</option>
              <option value="Pending Confirmation">Pending Confirmation</option>
              <option value="Rejected">Rejected</option>
            </select>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 5, minWidth: 0 }}>
            <span style={{ fontSize: '0.78rem', fontWeight: 600, color: 'var(--farmer-secondary)', whiteSpace: 'nowrap' }}>
              OTP:
            </span>
              <select
                value={otpFilter}
                onChange={(e) => setOtpFilter(e.target.value)}
                className="h-8"
                style={{
                  padding: '0 8px',
                  borderRadius: 8,
                  border: '1px solid var(--farmer-border)',
                  background: '#FFFFFF',
                  fontSize: '0.8rem',
                }}
              >
              <option value="All">All OTP States</option>
              <option value="Verified">Verified</option>
              <option value="Not Required">Not Required</option>
              <option value="Pending">Pending</option>
              <option value="Cancelled">Cancelled</option>
              <option value="Expired">Expired</option>
              <option value="Rejected">Rejected</option>
            </select>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 5, minWidth: 0 }}>
            <span style={{ fontSize: '0.78rem', fontWeight: 600, color: 'var(--farmer-secondary)', whiteSpace: 'nowrap' }}>
              Payment:
            </span>
              <select
                value={paymentFilter}
                onChange={(e) => setPaymentFilter(e.target.value)}
                className="h-8"
                style={{
                  padding: '0 8px',
                  borderRadius: 8,
                  border: '1px solid var(--farmer-border)',
                  background: '#FFFFFF',
                  fontSize: '0.8rem',
                }}
              >
              <option value="All">All Payments</option>
              <option value="Paid">Paid</option>
              <option value="Pending">Pending</option>
              <option value="Partial">Partial</option>
            </select>
          </div>

          <button
            type="button"
            className="inline-flex items-center gap-1 h-8 px-3 rounded-lg border border-[#0F766E] bg-white text-xs font-semibold text-[#0F766E] hover:bg-[#CCFBF1]/40 focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 transition-colors cursor-pointer shrink-0 whitespace-nowrap"
            onClick={() => {
              setCategoryFilter(initialCategory);
              setCropFilter('All');
              setStatusFilter('All');
              setOtpFilter('All');
              setPaymentFilter('All');
              setDateFrom('');
              setDateTo('');
              setKpiFilter('all');
            }}
          >
            <span aria-hidden="true">↻</span>
            <span>Clear Filters</span>
          </button>
        </div>

        {/* Row 2: From Date, To Date (left-aligned) */}
        <div className="flex flex-wrap items-center justify-start gap-3.5 w-full">
          <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
            <span style={{ fontSize: '0.82rem', fontWeight: 600, color: 'var(--farmer-secondary)' }}>
              From Date:
            </span>
            <input
              type="date"
              value={dateFrom}
              onChange={(e) => setDateFrom(e.target.value)}
              className="h-8"
              style={{
                padding: '0 10px',
                borderRadius: 8,
                border: '1px solid var(--farmer-border)',
                background: '#FFFFFF',
                fontSize: '0.84rem',
              }}
            />
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
            <span style={{ fontSize: '0.82rem', fontWeight: 600, color: 'var(--farmer-secondary)' }}>
              To Date:
            </span>
            <input
              type="date"
              value={dateTo}
              onChange={(e) => setDateTo(e.target.value)}
              className="h-8"
              style={{
                padding: '0 10px',
                borderRadius: 8,
                border: '1px solid var(--farmer-border)',
                background: '#FFFFFF',
                fontSize: '0.84rem',
              }}
            />
          </div>
        </div>
      </div>

      {/* Main Table / Loading / Empty State */}
      {(isSalesLoading || isOrdersLoading) && activeSalesList.length === 0 ? (
        <div
          className="farmer-card"
          style={{
            padding: '48px 24px',
            textAlign: 'center',
            color: 'var(--farmer-secondary)',
          }}
        >
          <div style={{ fontSize: '2rem', marginBottom: 12 }}>⏳</div>
          <p style={{ fontWeight: 600, fontSize: '1rem', margin: '0 0 6px' }}>
            Fetching Sales Orders from Server...
          </p>
          <small>Please wait while we sync your transactions.</small>
        </div>
      ) : filteredSales.length === 0 ? (
        <div
          className="farmer-card"
          style={{
            padding: '48px 24px',
            textAlign: 'center',
            color: 'var(--farmer-secondary)',
          }}
        >
          <div style={{ fontSize: '2.5rem', marginBottom: 12 }}>📋</div>
          <h4 style={{ margin: '0 0 8px', color: 'var(--farmer-text)' }}>No Sales Orders Found</h4>
          <p style={{ margin: '0 0 16px', fontSize: '0.9rem', color: 'var(--farmer-secondary)' }}>
            {searchQuery || categoryFilter !== 'All' || cropFilter !== 'All' || statusFilter !== 'All' || otpFilter !== 'All'
              ? 'No sales orders match your selected filters. Try resetting the filters.'
              : 'You have not initiated any sale orders yet. Create your first sale order to start trading.'}
          </p>
          <button
            type="button"
            className="farmer-btn farmer-btn-primary farmer-btn-sm"
            onClick={() => navigateTo('sell')}
          >
            ➕ Create New Sale Order
          </button>
        </div>
      ) : (
        <div className="farmer-card" style={{ padding: '20px' }}>
          <DataTable columns={columns} rows={paginatedSales} />
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              marginTop: 16,
              gap: 12,
              flexWrap: 'wrap',
            }}
          >
            <span style={{ fontSize: '0.82rem', color: 'var(--farmer-secondary)' }}>
              Page {currentPage} of {totalPages} (Showing {filteredSales.length} items)
            </span>
            <div style={{ display: 'flex', gap: 8 }}>
              <button
                type="button"
                className="farmer-btn farmer-btn-outline farmer-btn-sm"
                disabled={currentPage === 1}
                onClick={() => setCurrentPage((prev) => Math.max(1, prev - 1))}
              >
                Previous
              </button>
              <button
                type="button"
                className="farmer-btn farmer-btn-outline farmer-btn-sm"
                disabled={currentPage >= totalPages}
                onClick={() => setCurrentPage((prev) => Math.min(totalPages, prev + 1))}
              >
                Next
              </button>
            </div>
          </div>
        </div>
      )}
        </>
      )}

      {/* Accept Order Confirmation Modal */}
      {acceptModalOrder && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 backdrop-blur-[2px] p-4"
          role="dialog"
          aria-modal="true"
        >
          <div className="bg-white rounded-2xl shadow-xl border border-slate-200 w-full max-w-md overflow-hidden">
            <div className="bg-teal-50 border-b border-teal-100 px-5 py-3.5 flex items-center justify-between">
              <h4 className="text-sm font-bold text-[#0F766E]">
                Accept Order {acceptModalOrder.transactionId || acceptModalOrder.id}
              </h4>
              <button
                type="button"
                onClick={() => setAcceptModalOrder(null)}
                className="text-slate-500 hover:text-slate-800 text-sm font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>
            <div className="p-5 space-y-2 text-xs text-slate-700">
              <p>
                Confirm acceptance of{' '}
                <strong>
                  {acceptModalOrder.cropName} ({acceptModalOrder.quantity} {acceptModalOrder.unit})
                </strong>{' '}
                from <strong>{acceptModalOrder.buyerName}</strong>?
              </p>
              <p className="text-slate-500">
                Status will be updated to <strong>Processing</strong> across sender and receiver portals.
              </p>
            </div>
            <div className="bg-slate-50 border-t border-slate-200 px-5 py-3 flex justify-end gap-2">
              <button
                type="button"
                disabled={Boolean(busyOrderId)}
                onClick={() => setAcceptModalOrder(null)}
                className="h-9 px-3.5 rounded-lg bg-white border border-slate-300 text-slate-700 text-xs font-semibold cursor-pointer"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={Boolean(busyOrderId)}
                onClick={async () => {
                  const targetOrderId =
                    acceptModalOrder.salesId ||
                    acceptModalOrder.transactionId ||
                    acceptModalOrder.orderId ||
                    acceptModalOrder.id;
                  const ok = await runTableAction(
                    targetOrderId,
                    () => acceptFarmerOrder(targetOrderId),
                    `Order ${targetOrderId} accepted successfully.`
                  );
                  if (ok) setAcceptModalOrder(null);
                }}
                className="h-9 px-4 rounded-lg bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-semibold cursor-pointer disabled:opacity-50"
              >
                {busyOrderId ? 'Accepting...' : 'Confirm Accept'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Reject Order Confirmation Modal */}
      {rejectModalOrder && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 backdrop-blur-[2px] p-4"
          role="dialog"
          aria-modal="true"
        >
          <div className="bg-white rounded-2xl shadow-xl border border-slate-200 w-full max-w-md overflow-hidden">
            <div className="bg-red-50 border-b border-red-100 px-5 py-3.5 flex items-center justify-between">
              <h4 className="text-sm font-bold text-red-700">
                Reject Order {rejectModalOrder.transactionId || rejectModalOrder.id}
              </h4>
              <button
                type="button"
                onClick={() => setRejectModalOrder(null)}
                className="text-slate-500 hover:text-slate-800 text-sm font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>
            <div className="p-5 space-y-3">
              <p className="text-xs text-slate-600">
                Please provide a mandatory reason for rejecting this{' '}
                <strong>{rejectModalOrder.buyerCategory || 'buyer'}</strong> order.
              </p>
              <textarea
                rows={3}
                value={rejectReason}
                onChange={(e) => {
                  setRejectReason(e.target.value);
                  if (rejectReasonError) setRejectReasonError('');
                }}
                placeholder="Enter rejection reason..."
                className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs text-slate-900 focus:outline-none focus:ring-2 focus:ring-red-300"
              />
              {rejectReasonError && (
                <p className="text-xs font-semibold text-red-600">{rejectReasonError}</p>
              )}
            </div>
            <div className="bg-slate-50 border-t border-slate-200 px-5 py-3 flex justify-end gap-2">
              <button
                type="button"
                onClick={() => setRejectModalOrder(null)}
                className="h-9 px-3.5 rounded-lg bg-white border border-slate-300 text-slate-700 text-xs font-semibold cursor-pointer"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={Boolean(busyOrderId)}
                onClick={async () => {
                  if (!rejectReason.trim()) {
                    setRejectReasonError('Rejection reason is required.');
                    return;
                  }
                  const targetOrderId =
                    rejectModalOrder.salesId ||
                    rejectModalOrder.transactionId ||
                    rejectModalOrder.orderId ||
                    rejectModalOrder.id;
                  const ok = await runTableAction(
                    targetOrderId,
                    () => rejectFarmerOrder(targetOrderId, rejectReason.trim()),
                    `Order ${targetOrderId} rejected successfully.`
                  );
                  if (ok) setRejectModalOrder(null);
                }}
                className="h-9 px-4 rounded-lg bg-red-600 hover:bg-red-700 text-white text-xs font-semibold cursor-pointer disabled:opacity-50"
              >
                {busyOrderId ? 'Rejecting...' : 'Confirm Reject'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export default MySales;
