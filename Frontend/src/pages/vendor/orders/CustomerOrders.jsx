import { useState, useMemo, useEffect, useCallback, useRef } from 'react';
import { useNavigate } from 'react-router-dom';
import { toast } from 'sonner';
import {
  Plus,
  Eye,
  ArrowRight,
  Check,
  XCircle,
  Loader2,
  RefreshCw,
} from 'lucide-react';
import { useVendor } from '../../../hooks/useVendor';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate, isDateInRange } from '../../../utils/formatDate';
import { ORDER_STATUSES, VALID_ORDER_TRANSITIONS } from '../../../utils/constants';
import { exportToCSV, printDocumentSummary } from '../../../utils/exportUtils';
import VendorPageHeader from '../VendorPageHeader';
import VendorSearch from '../VendorSearch';
import VendorFilters from '../VendorFilters';
import VendorDataTable from '../VendorDataTable';
import VendorPagination from '../VendorPagination';
import VendorStatusBadge from '../VendorStatusBadge';
import VendorExportMenu from '../VendorExportMenu';
import OrderSummaryCarousel from './OrderSummaryCarousel';
import RejectOrderModal from './RejectOrderModal';
import OrderDetails from './OrderDetails';
import CentralizedTransactionsPanel from '../../../components/shared/transactions/CentralizedTransactionsPanel';
import {
  fetchVendorOrderByIdApi,
  fetchVendorOrderHistoryApi,
  acceptVendorOrderApi,
  rejectVendorOrderApi,
} from '../../../services/vendorApiService';

const TABS = ['All', ...ORDER_STATUSES];
const NEW_ORDER_STATUSES = ['New', 'Pending', 'Confirmed'];
const ACCEPTED_ORDER_STATUSES = [
  'Accepted',
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];
const REJECTED_ORDER_STATUSES = ['Cancelled'];

export default function CustomerOrders() {
  const navigate = useNavigate();
  const { customers, updateOrderStatus, refreshVendorPortalData } = useVendor();

  const [historyOrders, setHistoryOrders] = useState([]);
  const [isLoadingOrders, setIsLoadingOrders] = useState(true);
  const [ordersError, setOrdersError] = useState(null);

  const [activeTab, setActiveTab] = useState('All');
  const [activeContainerFilter, setActiveContainerFilter] = useState(null); // null | 'new_orders' | 'accepted_orders' | 'rejected_orders'
  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);

  const [filters, setFilters] = useState({
    datePreset: 'All Time',
    customerId: 'All',
    otpStatus: 'All',
    paymentStatus: 'All',
  });

  const [selectedOrderId, setSelectedOrderId] = useState(null);
  const [selectedOrderDetail, setSelectedOrderDetail] = useState(null);
  const [acceptingOrder, setAcceptingOrder] = useState(null);
  const [rejectingOrder, setRejectingOrder] = useState(null);
  const [processingOrderId, setProcessingOrderId] = useState(null);
  const [isRefreshing, setIsRefreshing] = useState(false);
  const [viewMode, setViewMode] = useState('orders'); // 'orders' | 'centralized'
  const actionInFlightRef = useRef(false);

  const loadOrderHistory = useCallback(async (silent = false) => {
    if (!silent) {
      setIsLoadingOrders(true);
    }
    setOrdersError(null);
    try {
      const [pendingRes, historyRes] = await Promise.all([
        fetchVendorOrderHistoryApi({ status: 'Pending', pageSize: 200 }),
        fetchVendorOrderHistoryApi({ status: 'All', pageSize: 200 }),
      ]);
      const combined = [...(pendingRes?.items || []), ...(historyRes?.items || [])];
      const seen = new Set();
      const merged = combined.filter((item) => {
        const key = String(item?.rawId ?? item?.id ?? '').trim();
        if (!key || seen.has(key)) return false;
        seen.add(key);
        return true;
      });
      setHistoryOrders(merged);
    } catch (err) {
      const message = err?.message || 'Failed to load vendor order history.';
      setOrdersError(message);
    } finally {
      if (!silent) {
        setIsLoadingOrders(false);
      }
    }
  }, []);

  useEffect(() => {
    loadOrderHistory(false);
  }, [loadOrderHistory]);

  // Deduplicate orders strictly by backend rawId / id so counts never double-count
  const uniqueOrders = useMemo(() => {
    const seen = new Set();
    return (historyOrders || []).filter((o) => {
      const key = String(o.rawId || o.id || '').trim();
      if (!key || seen.has(key)) return false;
      seen.add(key);
      return true;
    });
  }, [historyOrders]);

  const selectedOrder = useMemo(() => {
    if (!selectedOrderId) return null;
    const fromList = uniqueOrders.find((o) => o.id === selectedOrderId) || null;
    if (selectedOrderDetail && selectedOrderDetail.id === selectedOrderId) {
      return { ...fromList, ...selectedOrderDetail };
    }
    return fromList;
  }, [uniqueOrders, selectedOrderId, selectedOrderDetail]);

  useEffect(() => {
    let active = true;
    if (!selectedOrderId) {
      setSelectedOrderDetail(null);
      return;
    }
    const target = uniqueOrders.find((o) => o.id === selectedOrderId);
    fetchVendorOrderByIdApi(target?.rawId || selectedOrderId)
      .then((detail) => {
        if (active && detail) {
          setSelectedOrderDetail(detail);
        }
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [selectedOrderId, uniqueOrders]);

  // Existing status counts (preserved unchanged)
  const statusCounts = useMemo(() => {
    const counts = { All: uniqueOrders.length };
    ORDER_STATUSES.forEach((st) => {
      counts[st] = uniqueOrders.filter((o) => o.orderStatus === st).length;
    });
    return counts;
  }, [uniqueOrders]);

  const existingCarouselCounts = useMemo(
    () => ({
      newCount: statusCounts.New || 0,
      inFulfilmentCount:
        (statusCounts.Confirmed || 0) +
        (statusCounts.Processing || 0) +
        (statusCounts.Packed || 0) +
        (statusCounts.Shipped || 0) +
        (statusCounts.Delivered || 0),
      completedCount: statusCounts.Completed || 0,
      cancelledCount: statusCounts.Cancelled || 0,
    }),
    [statusCounts]
  );

  // Three new order management summary counts derived strictly from backend statuses
  const managementCounts = useMemo(
    () => ({
      newOrders: uniqueOrders.filter((o) =>
        NEW_ORDER_STATUSES.includes(o.orderStatus)
      ).length,
      acceptedOrders: uniqueOrders.filter((o) =>
        ACCEPTED_ORDER_STATUSES.includes(o.orderStatus)
      ).length,
      rejectedOrders: uniqueOrders.filter((o) =>
        REJECTED_ORDER_STATUSES.includes(o.orderStatus)
      ).length,
    }),
    [uniqueOrders]
  );

  // Filtered Orders
  const filteredOrders = useMemo(() => {
    return uniqueOrders.filter((o) => {
      if (activeContainerFilter === 'new_orders') {
        if (!NEW_ORDER_STATUSES.includes(o.orderStatus)) return false;
      } else if (activeContainerFilter === 'accepted_orders') {
        if (!ACCEPTED_ORDER_STATUSES.includes(o.orderStatus)) return false;
      } else if (activeContainerFilter === 'rejected_orders') {
        if (!REJECTED_ORDER_STATUSES.includes(o.orderStatus)) return false;
      } else if (activeTab !== 'All' && o.orderStatus !== activeTab) {
        return false;
      }

      if (
        debouncedSearch &&
        ![o.id, o.salesId, o.customerName, o.businessName, o.product, o.utrNumber, o.cancelReason]
          .filter(Boolean)
          .some((val) =>
            String(val).toLowerCase().includes(debouncedSearch.toLowerCase())
          )
      ) {
        return false;
      }

      if (
        filters.datePreset !== 'All Time' &&
        !isDateInRange(
          o.orderDate,
          filters.datePreset,
          '',
          '',
          new Date().toISOString().slice(0, 10)
        )
      ) {
        return false;
      }

      if (filters.customerId !== 'All' && o.customerId !== filters.customerId) {
        return false;
      }

      if (filters.otpStatus !== 'All' && o.otpStatus !== filters.otpStatus) {
        return false;
      }

      if (
        filters.paymentStatus !== 'All' &&
        o.paymentStatus !== filters.paymentStatus
      ) {
        return false;
      }

      return true;
    });
  }, [
    uniqueOrders,
    activeContainerFilter,
    activeTab,
    debouncedSearch,
    filters,
  ]);

  const pagination = usePagination(filteredOrders, 10);

  const handleSelectContainerFilter = useCallback(
    (nextFilter) => {
      setActiveContainerFilter(nextFilter);
      if (nextFilter) {
        setActiveTab('All');
      }
      pagination.goToPage(1);
    },
    [pagination]
  );

  const handleSelectTab = (tab) => {
    setActiveContainerFilter(null);
    setActiveTab(tab);
    pagination.goToPage(1);
  };

  const handleFilterChange = (key, value) => {
    setFilters((prev) => ({ ...prev, [key]: value }));
    pagination.goToPage(1);
  };

  const handleResetFilters = () => {
    setSearchQuery('');
    setActiveTab('All');
    setActiveContainerFilter(null);
    setFilters({
      datePreset: 'All Time',
      customerId: 'All',
      otpStatus: 'All',
      paymentStatus: 'All',
    });
    pagination.goToPage(1);
  };

  const handleRefreshOrders = async () => {
    if (isRefreshing) return;
    setIsRefreshing(true);
    try {
      await loadOrderHistory(true);
    } finally {
      setIsRefreshing(false);
    }
  };

  const applyUpdatedOrder = useCallback((updatedOrder) => {
    if (!updatedOrder) return;
    setHistoryOrders((prev) =>
      prev.map((item) => {
        const sameRawId =
          item.rawId != null &&
          updatedOrder.rawId != null &&
          String(item.rawId) === String(updatedOrder.rawId);
        const sameCode = item.id && updatedOrder.id && item.id === updatedOrder.id;
        return sameRawId || sameCode ? { ...item, ...updatedOrder } : item;
      })
    );
  }, []);

  const handleAcceptOrder = async (row) => {
    if (!row || actionInFlightRef.current || processingOrderId) return;
    const targetOrderId = row.rawId ?? row.id;
    if (!targetOrderId) {
      toast.error('Unable to determine order ID for acceptance.');
      return;
    }

    actionInFlightRef.current = true;
    setProcessingOrderId(row.id);
    try {
      const result = await acceptVendorOrderApi(targetOrderId);
      if (result?.order) {
        applyUpdatedOrder(result.order);
      }
      toast.success(result?.message || 'Order accepted.');
      setAcceptingOrder(null);
      await loadOrderHistory(true);
      if (typeof refreshVendorPortalData === 'function') {
        refreshVendorPortalData(false).catch(() => {});
      }
    } catch (err) {
      toast.error(err?.message || 'Failed to accept order.');
    } finally {
      actionInFlightRef.current = false;
      setProcessingOrderId(null);
    }
  };

  const handleConfirmRejectOrder = async (order, reason) => {
    if (!order || actionInFlightRef.current || processingOrderId) {
      return { success: false, message: 'Another order action is already in progress.' };
    }
    const targetOrderId = order.rawId ?? order.id;
    if (!targetOrderId) {
      const msg = 'Unable to determine order ID for rejection.';
      toast.error(msg);
      return { success: false, message: msg };
    }

    actionInFlightRef.current = true;
    setProcessingOrderId(order.id);
    try {
      const result = await rejectVendorOrderApi(targetOrderId, reason);
      if (result?.order) {
        applyUpdatedOrder(result.order);
      }
      setRejectingOrder(null);
      toast.success(result?.message || 'Order rejected.');
      await loadOrderHistory(true);
      if (typeof refreshVendorPortalData === 'function') {
        refreshVendorPortalData(false).catch(() => {});
      }
      return { success: true, order: result?.order || null };
    } catch (err) {
      const msg = err?.message || 'Failed to reject order.';
      toast.error(msg);
      return { success: false, message: msg };
    } finally {
      actionInFlightRef.current = false;
      setProcessingOrderId(null);
    }
  };

  const handleAdvanceStatus = async (row, nextStep) => {
    if (!row || !nextStep || actionInFlightRef.current || processingOrderId) return;
    actionInFlightRef.current = true;
    setProcessingOrderId(row.id);
    try {
      const res = await updateOrderStatus(
        row.id,
        nextStep,
        `Status advanced to ${nextStep}`
      );
      if (res?.success) {
        await loadOrderHistory(true);
      }
    } finally {
      actionInFlightRef.current = false;
      setProcessingOrderId(null);
    }
  };

  const handleExportCSV = () => {
    exportToCSV(
      filteredOrders,
      [
        { key: 'id', label: 'Order ID' },
        { key: 'salesId', label: 'Sales ID' },
        { key: 'customerName', label: 'Customer Name' },
        { key: 'product', label: 'Product' },
        { key: 'quantity', label: 'Quantity' },
        { key: 'unit', label: 'Unit' },
        { key: 'price', label: 'Price (INR)' },
        { key: 'totalAmount', label: 'Total Amount (INR)' },
        { key: 'orderDate', label: 'Order Date' },
        { key: 'expectedDeliveryDate', label: 'Expected Delivery Date' },
        { key: 'utrNumber', label: 'UTR Number' },
        { key: 'otpStatus', label: 'OTP Status' },
        { key: 'paymentStatus', label: 'Payment Status' },
        { key: 'orderStatus', label: 'Order Status' },
      ],
      'Vendor_Customer_Orders'
    );
  };

  const handlePrintOrders = () => {
    printDocumentSummary({
      title: 'Customer Orders & Fulfilment Register',
      subtitle: `Filter: ${activeContainerFilter || activeTab} | Total Orders: ${filteredOrders.length}`,
      metadata: [
        { label: 'Total Orders', value: String(uniqueOrders.length) },
        {
          label: 'Active Pipeline Orders',
          value: String(
            uniqueOrders.length -
              (statusCounts.Completed || 0) -
              (statusCounts.Cancelled || 0)
          ),
        },
        { label: 'Completed Orders', value: String(statusCounts.Completed || 0) },
        { label: 'Cancelled Orders', value: String(statusCounts.Cancelled || 0) },
      ],
      items: filteredOrders.map((o) => ({
        'Order ID': o.id,
        Customer: o.customerName,
        Product: o.product,
        Qty: `${o.quantity} ${o.unit}`,
        'Total Amount': formatCurrency(o.totalAmount),
        'Order Date': formatDate(o.orderDate),
        'Expected Delivery': formatDate(o.expectedDeliveryDate),
        OTP: o.otpStatus,
        Status: o.orderStatus,
      })),
    });
  };

  const filterConfig = [
    {
      key: 'datePreset',
      label: 'Order Date Range',
      value: filters.datePreset,
      options: [
        { label: 'All Time', value: 'All Time' },
        { label: 'Today', value: 'Today' },
        { label: 'Yesterday', value: 'Yesterday' },
        { label: 'Last 7 Days', value: 'Last 7 Days' },
        { label: 'This Month', value: 'This Month' },
        { label: 'Last Month', value: 'Last Month' },
      ],
    },
    {
      key: 'customerId',
      label: 'Customer',
      value: filters.customerId,
      options: [
        { label: 'All Customers', value: 'All' },
        ...customers.map((c) => ({ label: c.customerName, value: c.id })),
      ],
    },
    {
      key: 'otpStatus',
      label: 'OTP Status',
      value: filters.otpStatus,
      options: [
        { label: 'All OTP Status', value: 'All' },
        { label: 'Verified', value: 'Verified' },
        { label: 'Pending', value: 'Pending' },
        { label: 'Cancelled', value: 'Cancelled' },
      ],
    },
    {
      key: 'paymentStatus',
      label: 'Payment Status',
      value: filters.paymentStatus,
      options: [
        { label: 'All Payment Status', value: 'All' },
        { label: 'Pending', value: 'Pending' },
        { label: 'Partially Paid', value: 'Partially Paid' },
        { label: 'Paid', value: 'Paid' },
        { label: 'Failed', value: 'Failed' },
        { label: 'Refunded', value: 'Refunded' },
        { label: 'Cancelled', value: 'Cancelled' },
      ],
    },
  ];

  // 13 Columns (existing columns preserved + Accept / Reject / Manage actions)
  const columns = [
    {
      key: 'id',
      label: 'Order ID',
      render: (row) => (
        <div>
          <span className="font-bold text-brand-primary block">{row.id}</span>
          <span className="text-[11px] font-mono text-brand-muted">
            {row.salesId}
          </span>
        </div>
      ),
    },
    {
      key: 'customerName',
      label: 'Customer Name',
      render: (row) => (
        <div>
          <span className="font-semibold text-brand-text block">
            {row.customerName}
          </span>
          <span className="text-[11px] text-brand-muted">
            {row.businessName || row.customerId}
          </span>
        </div>
      ),
    },
    {
      key: 'product',
      label: 'Product',
      render: (row) => (
        <div>
          <span className="font-medium text-brand-text block">{row.product}</span>
          <span className="text-[11px] font-mono text-brand-primary">
            {(row.batchReferences || [])[0] || 'Standard Batch'}
          </span>
        </div>
      ),
    },
    {
      key: 'quantity',
      label: 'Quantity',
      align: 'right',
      render: (row) => <span className="font-semibold">{row.quantity}</span>,
    },
    {
      key: 'unit',
      label: 'Unit',
      render: (row) => <span className="text-brand-muted">{row.unit}</span>,
    },
    {
      key: 'price',
      label: 'Price',
      align: 'right',
      render: (row) => <span className="font-medium">{formatCurrency(row.price)}</span>,
    },
    {
      key: 'totalAmount',
      label: 'Total Amount',
      align: 'right',
      render: (row) => (
        <span className="font-bold text-brand-primary">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'orderDate',
      label: 'Order Date',
      render: (row) => <span>{formatDate(row.orderDate)}</span>,
    },
    {
      key: 'expectedDeliveryDate',
      label: 'Expected Delivery Date',
      render: (row) => <span>{formatDate(row.expectedDeliveryDate)}</span>,
    },
    {
      key: 'utrNumber',
      label: 'UTR Number',
      render: (row) =>
        row.utrNumber ? (
          <span
            className="font-mono text-xs font-semibold text-brand-text whitespace-nowrap"
            title={row.utrNumber}
          >
            {row.utrNumber}
          </span>
        ) : (
          <span className="text-xs text-brand-muted">N/A</span>
        ),
    },
    {
      key: 'otpStatus',
      label: 'OTP Status',
      render: (row) => <VendorStatusBadge status={row.otpStatus} />,
    },
    {
      key: 'paymentStatus',
      label: 'Payment Status',
      render: (row) => (
        <div className="space-y-0.5">
          <VendorStatusBadge status={row.paymentStatus} />
          {row.paymentStatus === 'Partially Paid' && (
            <p className="text-[10px] text-brand-muted whitespace-nowrap">
              Paid {formatCurrency(row.receivedAmount || 0)} • Due{' '}
              {formatCurrency(row.dueAmount ?? Math.max(0, Number(row.totalAmount || 0) - Number(row.receivedAmount || 0)))}
            </p>
          )}
        </div>
      ),
    },
    {
      key: 'orderStatus',
      label: 'Order Status',
      render: (row) => (
        <div className="space-y-0.5">
          <VendorStatusBadge status={row.orderStatus} />
          {row.orderStatus === 'Cancelled' && row.cancelReason && (
            <p
              className="text-[10px] text-red-600 max-w-[150px] truncate"
              title={row.cancelReason}
            >
              Reason: {row.cancelReason}
            </p>
          )}
        </div>
      ),
    },
    {
      key: 'actions',
      label: 'Actions',
      align: 'right',
      render: (row) => {
        const isPendingVendorAction = NEW_ORDER_STATUSES.includes(row.orderStatus);
        const allowedNext = VALID_ORDER_TRANSITIONS[row.orderStatus] || [];
        const nextStep = allowedNext.find((s) => s !== 'Cancelled') || null;
        const isRowBusy = processingOrderId === row.id;
        const canRejectRow =
          isPendingVendorAction && Number(row.amountReceived || 0) === 0;

        return (
          <div className="inline-flex items-center justify-end gap-1.5 whitespace-nowrap">
            {isPendingVendorAction ? (
              <>
                <button
                  type="button"
                  disabled={Boolean(processingOrderId)}
                  onClick={() => setAcceptingOrder(row)}
                  className="h-8 inline-flex items-center gap-1 px-2.5 text-xs font-bold rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shrink-0 disabled:opacity-50"
                  title="Accept order into processing"
                >
                  {isRowBusy ? (
                    <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
                  ) : (
                    <Check className="w-3.5 h-3.5 shrink-0" />
                  )}
                  <span>Accept</span>
                </button>

                {canRejectRow && (
                  <button
                    type="button"
                    disabled={Boolean(processingOrderId)}
                    onClick={() => setRejectingOrder(row)}
                    className="h-8 inline-flex items-center gap-1 px-2.5 text-xs font-bold rounded-lg border border-red-200 bg-red-50 text-red-700 hover:bg-red-600 hover:text-white transition-colors cursor-pointer shrink-0 disabled:opacity-50"
                    title="Reject order with reason"
                  >
                    <XCircle className="w-3.5 h-3.5 shrink-0" />
                    <span>Reject</span>
                  </button>
                )}
              </>
            ) : (
              <>
                {ACCEPTED_ORDER_STATUSES.includes(row.orderStatus) && (
                  <button
                    type="button"
                    disabled
                    className="h-8 inline-flex items-center gap-1 px-2.5 text-xs font-bold rounded-lg bg-emerald-50 text-[#15803D] border border-emerald-200 cursor-default shrink-0"
                    title="Order Accepted"
                  >
                    <Check className="w-3.5 h-3.5 shrink-0" />
                    <span>Accepted</span>
                  </button>
                )}
                {nextStep && (
                  <button
                    type="button"
                    disabled={Boolean(processingOrderId)}
                    onClick={() => handleAdvanceStatus(row, nextStep)}
                    className="h-8 inline-flex items-center gap-1 px-2.5 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer shrink-0 disabled:opacity-50"
                    title={`Advance to ${nextStep}`}
                  >
                    {isRowBusy ? (
                      <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
                    ) : (
                      <>
                        <span>{nextStep}</span>
                        <ArrowRight className="w-3.5 h-3.5 shrink-0 !max-w-none" />
                      </>
                    )}
                  </button>
                )}
              </>
            )}

            <button
              type="button"
              onClick={() => setSelectedOrderId(row.id)}
              className="h-8 inline-flex items-center gap-1.5 px-2.5 text-xs font-semibold rounded-lg bg-brand-light text-brand-primary border border-brand-secondary/30 hover:bg-brand-primary hover:text-white transition-colors cursor-pointer shrink-0"
              title="View Order Details & Timeline"
            >
              <Eye className="w-3.5 h-3.5 shrink-0 !max-w-none" />
              <span>Manage</span>
            </button>
          </div>
        );
      },
    },
  ];

  const activeFilterLabel =
    activeContainerFilter === 'new_orders'
      ? 'New Orders'
      : activeContainerFilter === 'accepted_orders'
      ? 'Accepted Orders'
      : activeContainerFilter === 'rejected_orders'
      ? 'Rejected Orders'
      : activeTab;

  return (
    <div className="space-y-6">
      <VendorPageHeader
        title="Customer Orders & Fulfilment Pipeline"
        subtitle="Manage customer order acceptance, rejection, OTP confirmation, packing, shipping, delivery, and completion"
        badge={`${uniqueOrders.length} Total Orders`}
        actions={
          <>
            <button
              type="button"
              onClick={handleRefreshOrders}
              disabled={isRefreshing}
              className="inline-flex items-center gap-1.5 px-3 py-2 text-xs font-semibold rounded-lg bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer disabled:opacity-50"
            >
              <RefreshCw
                className={`w-3.5 h-3.5 ${isRefreshing ? 'animate-spin' : ''}`}
              />
              <span>Refresh</span>
            </button>
            <VendorExportMenu
              onExportCSV={handleExportCSV}
              onPrint={handlePrintOrders}
              label="Export Orders"
            />
            <button
              type="button"
              onClick={() => navigate('/vendor/sales/new')}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer"
            >
              <Plus className="w-4 h-4" />
              Create New Order
            </button>
          </>
        }
      />

      {/* View Switcher */}
      <div className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          onClick={() => setViewMode('orders')}
          className={`px-3.5 py-2 rounded-xl text-xs font-bold transition-colors cursor-pointer ${
            viewMode === 'orders'
              ? 'bg-[#0F766E] text-white shadow-xs'
              : 'bg-white text-[#475569] border border-[#E2E8F0] hover:bg-slate-50'
          }`}
        >
          Orders Fulfilment Pipeline
        </button>
        <button
          type="button"
          onClick={() => setViewMode('centralized')}
          className={`px-3.5 py-2 rounded-xl text-xs font-bold transition-colors cursor-pointer ${
            viewMode === 'centralized'
              ? 'bg-[#0F766E] text-white shadow-xs'
              : 'bg-white text-[#475569] border border-[#E2E8F0] hover:bg-slate-50'
          }`}
        >
          Centralized Sync View (All Portals)
        </button>
      </div>

      {viewMode === 'centralized' ? (
        <CentralizedTransactionsPanel
          portal="Vendor"
          onAcceptOrder={(row) => {
            const match = uniqueOrders.find(
              (o) =>
                o.salesId === row.transactionId ||
                o.id === row.orderReference ||
                o.id === row.transactionId
            );
            if (match) setAcceptingOrder(match);
          }}
          onRejectOrder={(row) => {
            const match = uniqueOrders.find(
              (o) =>
                o.salesId === row.transactionId ||
                o.id === row.orderReference ||
                o.id === row.transactionId
            );
            if (match) setRejectingOrder(match);
          }}
        />
      ) : (
        <>
      {/* Horizontal Summary Carousel: 4 Existing Containers + 3 Order Management Containers */}
      <OrderSummaryCarousel
        existingCounts={existingCarouselCounts}
        managementCounts={managementCounts}
        activeFilter={activeContainerFilter}
        onSelectFilter={handleSelectContainerFilter}
      />

      {/* 8 Order Status Tabs (+ All) */}
      <div className="bg-brand-surface border border-brand-border rounded-xl p-2 flex flex-wrap items-center gap-1.5 shadow-xs">
        {TABS.map((tab) => {
          const active = !activeContainerFilter && activeTab === tab;
          return (
            <button
              key={tab}
              type="button"
              onClick={() => handleSelectTab(tab)}
              className={`inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-bold transition-colors cursor-pointer ${
                active
                  ? 'bg-brand-primary text-white shadow-xs'
                  : 'text-brand-muted hover:bg-brand-light/50 hover:text-brand-primary'
              }`}
            >
              <span>{tab}</span>
              <span
                className={`px-1.5 py-0.5 rounded-full text-[10px] ${
                  active
                    ? 'bg-white/20 text-white'
                    : 'bg-brand-background text-brand-text'
                }`}
              >
                {statusCounts[tab] || 0}
              </span>
            </button>
          );
        })}
      </div>

      {/* Search & Filters */}
      <div className="bg-brand-surface border border-brand-border rounded-xl p-4 space-y-4 shadow-xs">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-3">
          <div className="w-full md:w-96">
            <VendorSearch
              value={searchQuery}
              onChange={(val) => {
                setSearchQuery(val);
                pagination.goToPage(1);
              }}
              placeholder="Search Order ID, Sales ID, Customer Name, Product..."
            />
          </div>
          <div className="text-xs text-brand-muted">
            Showing <strong>{filteredOrders.length}</strong> orders in{' '}
            <strong>{activeFilterLabel}</strong>
          </div>
        </div>

        <VendorFilters
          filters={filterConfig}
          onFilterChange={handleFilterChange}
          onReset={handleResetFilters}
        />
      </div>

      {/* Orders Table */}
      <div className="bg-brand-surface border border-brand-border rounded-xl overflow-hidden shadow-xs">
        <VendorDataTable
          columns={columns}
          data={pagination.paginatedData}
          rowKey="id"
          isLoading={isLoadingOrders}
          error={ordersError}
          onRetry={() => loadOrderHistory(false)}
          enablePagination={false}
          emptyTitle={
            activeContainerFilter === 'new_orders'
              ? 'No New Orders Available'
              : activeContainerFilter === 'accepted_orders'
              ? 'No Accepted Orders Available'
              : activeContainerFilter === 'rejected_orders'
              ? 'No Rejected Orders Available'
              : `No ${activeTab === 'All' ? '' : activeTab} Orders Found`
          }
          emptyDescription="Select a different summary container, status tab, or adjust your search filters."
        />
        <VendorPagination {...pagination} />
      </div>
        </>
      )}

      {/* Accept Order Confirmation Modal */}
      {acceptingOrder && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 backdrop-blur-[2px] p-4"
          role="dialog"
          aria-modal="true"
        >
          <div className="w-full max-w-md rounded-2xl bg-white border border-[#E2E8F0] shadow-xl overflow-hidden">
            <div className="px-5 py-3.5 bg-teal-50 border-b border-teal-100 flex items-center justify-between">
              <h3 className="text-sm font-bold text-[#0F766E]">
                Accept Order {acceptingOrder.id}
              </h3>
              <button
                type="button"
                onClick={() => setAcceptingOrder(null)}
                className="text-slate-500 hover:text-slate-800 text-sm font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>
            <div className="p-5 space-y-2 text-xs text-slate-700">
              <p>
                Accept customer order <strong>{acceptingOrder.id}</strong> for{' '}
                <strong>{acceptingOrder.product}</strong> ({acceptingOrder.quantity} {acceptingOrder.unit})?
              </p>
              <p className="text-slate-500">
                Order status will transition to <strong>Processing</strong> and appear in the customer portal.
              </p>
            </div>
            <div className="px-5 py-3 bg-slate-50 border-t border-[#E2E8F0] flex justify-end gap-2">
              <button
                type="button"
                disabled={Boolean(processingOrderId)}
                onClick={() => setAcceptingOrder(null)}
                className="h-9 px-3.5 rounded-lg border border-slate-300 bg-white text-slate-700 text-xs font-semibold cursor-pointer"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={Boolean(processingOrderId)}
                onClick={() => handleAcceptOrder(acceptingOrder)}
                className="h-9 px-4 rounded-lg bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-semibold inline-flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
              >
                {processingOrderId === acceptingOrder.id && (
                  <Loader2 className="w-3.5 h-3.5 animate-spin" />
                )}
                <span>Confirm Accept</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Reject Order Confirmation Modal */}
      <RejectOrderModal
        order={rejectingOrder}
        isOpen={Boolean(rejectingOrder)}
        isSubmitting={Boolean(rejectingOrder && processingOrderId === rejectingOrder.id)}
        onConfirm={handleConfirmRejectOrder}
        onClose={() => setRejectingOrder(null)}
      />

      {/* Order Details & Status Update Modal */}
      <OrderDetails
        order={selectedOrder}
        isOpen={Boolean(selectedOrder)}
        onClose={() => setSelectedOrderId(null)}
      />
    </div>
  );
}
