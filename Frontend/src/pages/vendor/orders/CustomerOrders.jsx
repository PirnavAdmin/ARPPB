import { useState, useMemo, useEffect, useCallback } from 'react';
import { useNavigate } from 'react-router-dom';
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
import { fetchVendorOrderByIdApi } from '../../../services/vendorApiService';

const TABS = ['All', ...ORDER_STATUSES];
const NEW_ORDER_STATUSES = ['New', 'Confirmed'];
const ACCEPTED_ORDER_STATUSES = [
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];
const REJECTED_ORDER_STATUSES = ['Cancelled'];

export default function CustomerOrders() {
  const navigate = useNavigate();
  const { orders, customers, updateOrderStatus, refreshVendorPortalData } = useVendor();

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
  const [rejectingOrder, setRejectingOrder] = useState(null);
  const [processingOrderId, setProcessingOrderId] = useState(null);
  const [isRefreshing, setIsRefreshing] = useState(false);

  // Deduplicate orders strictly by backend rawId / id so counts never double-count
  const uniqueOrders = useMemo(() => {
    const seen = new Set();
    return (orders || []).filter((o) => {
      const key = String(o.rawId || o.id || '').trim();
      if (!key || seen.has(key)) return false;
      seen.add(key);
      return true;
    });
  }, [orders]);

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
    if (isRefreshing || typeof refreshVendorPortalData !== 'function') return;
    setIsRefreshing(true);
    try {
      await refreshVendorPortalData(false);
    } finally {
      setIsRefreshing(false);
    }
  };

  const handleAcceptOrder = async (row) => {
    if (!row || processingOrderId) return;

    // Backend sp_vp_order_update_status requires OTP verification before a 'New' order can progress
    if (row.orderStatus === 'New' && row.otpStatus !== 'Verified') {
      setSelectedOrderId(row.id);
      return;
    }

    setProcessingOrderId(row.id);
    try {
      await updateOrderStatus(
        row.id,
        'Processing',
        'Order accepted by vendor'
      );
    } finally {
      setProcessingOrderId(null);
    }
  };

  const handleConfirmRejectOrder = async (order, reason) => {
    if (!order || processingOrderId) {
      return { success: false, message: 'Another order action is already in progress.' };
    }
    setProcessingOrderId(order.id);
    try {
      const res = await updateOrderStatus(order.id, 'Cancelled', reason);
      if (res?.success) {
        setRejectingOrder(null);
      }
      return res;
    } finally {
      setProcessingOrderId(null);
    }
  };

  const handleAdvanceStatus = async (row, nextStep) => {
    if (!row || !nextStep || processingOrderId) return;
    setProcessingOrderId(row.id);
    try {
      await updateOrderStatus(
        row.id,
        nextStep,
        `Status advanced to ${nextStep}`
      );
    } finally {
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
                  onClick={() => handleAcceptOrder(row)}
                  className="h-8 inline-flex items-center gap-1 px-2.5 text-xs font-bold rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shrink-0 disabled:opacity-50"
                  title={
                    row.orderStatus === 'New' && row.otpStatus !== 'Verified'
                      ? 'Verify customer OTP to accept & confirm order'
                      : 'Accept order into processing'
                  }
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
              nextStep && (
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
              )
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
