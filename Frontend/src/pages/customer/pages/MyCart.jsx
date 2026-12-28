import { useState, useEffect, useMemo } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  ShoppingCart,
  Plus,
  Minus,
  Trash2,
  ArrowLeft,
  ClipboardCheck,
  MapPin,
  ShieldCheck,
  PackageCheck,
  Award,
  Store,
  AlertCircle,
  Loader2,
  UserCheck,
} from 'lucide-react';
import { useCustomer } from '../context/useCustomer';
import CustomerPageHeader from '../components/CustomerPageHeader';
import CustomerEmptyState from '../components/CustomerEmptyState';
import CustomerModal from '../components/CustomerModal';
import { AddDeliveryAddressModal } from '../components/AddDeliveryAddressModal';
import { VendorPaymentSelector } from '../components/VendorPaymentSelector';
import { CUSTOMER_PAYMENT_METHODS } from '../../../services/customer/customerPaymentService';
import { formatCurrency } from '../../../utils/formatCurrency';
import { resolveProductImage } from '../data/productImageResolver';

export function MyCart() {
  const navigate = useNavigate();
  const {
    profile,
    cartItems,
    cartItemCount,
    cartTotalUnits,
    cartSubtotal,
    cartLoading,
    cartError,
    checkoutLoading,
    checkoutError,
    updateCartQuantity,
    removeFromCart,
    placeOrdersFromCart,
    addDeliveryAddress,
    loadCartPaymentOptions,
  } = useCustomer();

  const [isReviewOpen, setIsReviewOpen] = useState(false);
  const [isAddAddressOpen, setIsAddAddressOpen] = useState(false);
  const [selectedAddressId, setSelectedAddressId] = useState('');
  const [orderSubmittedInfo, setOrderSubmittedInfo] = useState(null);
  const [paymentOptionsByVendor, setPaymentOptionsByVendor] = useState({});
  const [paymentOptionsByFarmer, setPaymentOptionsByFarmer] = useState({});
  const [paymentOptionsByMiddleman, setPaymentOptionsByMiddleman] = useState({});
  const [paymentOptionsLoading, setPaymentOptionsLoading] = useState(false);
  const [paymentOptionsNotice, setPaymentOptionsNotice] = useState('');
  const [paymentSelections, setPaymentSelections] = useState({});
  const [paymentErrors, setPaymentErrors] = useState({});

  const sellerGroups = useMemo(() => {
    const groups = {};
    cartItems.forEach((item) => {
      const sType = item.sellerType || item.product?.sellerType || 'Vendor';
      const sName = item.product?.sellerName || `Verified ${sType}`;
      const vId =
        item.sellerId ??
        item.vendorId ??
        item.product?.middlemanUserId ??
        item.product?.sellerId ??
        item.product?.vendorId ??
        null;
      const groupKey = `${sType}::${sName}`;
      if (!groups[groupKey]) {
        groups[groupKey] = {
          groupKey,
          sellerType: sType,
          sellerName: sName,
          sellerId: vId,
          vendorId: sType === 'Vendor' ? vId : null,
          middlemanId: sType === 'Middleman' ? vId : null,
          items: [],
          subtotal: 0,
        };
      }
      groups[groupKey].items.push(item);
      groups[groupKey].subtotal += item.lineTotal;
    });
    return Object.values(groups);
  }, [cartItems]);

  const isMixedCart = useMemo(() => {
    const hasFarmer = sellerGroups.some((g) => g.sellerType === 'Farmer');
    const hasVendor = sellerGroups.some((g) => g.sellerType === 'Vendor');
    const hasMiddleman = sellerGroups.some((g) => g.sellerType === 'Middleman');
    return [hasFarmer, hasVendor, hasMiddleman].filter(Boolean).length > 1;
  }, [sellerGroups]);

  useEffect(() => {
    if (!isReviewOpen) return;
    if (isMixedCart) {
      setPaymentOptionsByVendor({});
      setPaymentOptionsByFarmer({});
      setPaymentOptionsByMiddleman({});
      setPaymentOptionsNotice('');
      return;
    }
    const vendorIds = Array.from(
      new Set(
        sellerGroups
          .filter((g) => g.sellerType === 'Vendor')
          .map((g) => g.vendorId)
          .filter((id) => id !== null && id !== undefined && Number(id) > 0)
      )
    );
    const farmerIds = Array.from(
      new Set(
        sellerGroups
          .filter((g) => g.sellerType === 'Farmer')
          .map((g) => g.sellerId)
          .filter((id) => id !== null && id !== undefined && Number(id) > 0)
      )
    );
    const middlemanIds = Array.from(
      new Set(
        sellerGroups
          .filter((g) => g.sellerType === 'Middleman')
          .map((g) => g.middlemanId ?? g.sellerId)
          .filter((id) => id !== null && id !== undefined && Number(id) > 0)
      )
    );
    if ((vendorIds.length === 0 && farmerIds.length === 0 && middlemanIds.length === 0) || !loadCartPaymentOptions) {
      setPaymentOptionsByVendor({});
      setPaymentOptionsByFarmer({});
      setPaymentOptionsByMiddleman({});
      setPaymentOptionsNotice('');
      return;
    }
    let cancelled = false;
    setPaymentOptionsLoading(true);
    loadCartPaymentOptions(vendorIds, farmerIds, middlemanIds)
      .then((res) => {
        if (cancelled || !res) return;
        setPaymentOptionsByVendor(res.vendors || {});
        setPaymentOptionsByFarmer(res.farmers || {});
        setPaymentOptionsByMiddleman(res.middlemen || {});
        setPaymentOptionsNotice(res.errorMessage || '');
      })
      .catch((err) => {
        if (cancelled) return;
        setPaymentOptionsByVendor({});
        setPaymentOptionsByFarmer({});
        setPaymentOptionsByMiddleman({});
        setPaymentOptionsNotice(err?.message || 'Unable to load seller payment details.');
      })
      .finally(() => {
        if (!cancelled) setPaymentOptionsLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [isReviewOpen, isMixedCart, sellerGroups, loadCartPaymentOptions]);

  const selectedAddressObj =
    (profile.deliveryAddresses || []).find((a) => a.id === selectedAddressId) ||
    (profile.deliveryAddresses || []).find((a) => a.isDefault) ||
    profile.deliveryAddresses?.[0] ||
    null;

  const handleConfirmReviewOrder = async () => {
    const nextErrors = {};
    const enrichedSelections = {};
    sellerGroups.forEach((group) => {
      const sel = paymentSelections[group.groupKey] || {};
      const method = sel.paymentMethod || CUSTOMER_PAYMENT_METHODS.COD;
      enrichedSelections[group.groupKey] = {
        ...sel,
        vendorId: sel.vendorId ?? group.vendorId ?? group.middlemanId ?? group.sellerId ?? null,
        sellerName: sel.sellerName ?? group.sellerName,
        paymentMethod: method,
        transactionReference: sel.transactionReference || '',
      };
      if (
        (method === CUSTOMER_PAYMENT_METHODS.UPI ||
          method === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER) &&
        String(sel.transactionReference || '').trim().length < 6
      ) {
        nextErrors[group.groupKey] =
          'Please enter a valid UTR / Transaction Reference Number (at least 6 characters).';
      }
    });
    if (Object.keys(nextErrors).length > 0) {
      setPaymentErrors(nextErrors);
      return;
    }

    const res = await placeOrdersFromCart(selectedAddressObj, enrichedSelections);
    if (res && res.success) {
      setIsReviewOpen(false);
      setOrderSubmittedInfo({
        orders: res.orders || [],
        otps: res.otps || [],
      });
    }
  };

  return (
    <div className="space-y-4">
      <CustomerPageHeader
        title="My Cart"
        subtitle="Review selected raw agricultural products, adjust order quantities against available stock, and submit orders for OTP confirmation."
        icon={ShoppingCart}
        badge={`${cartItemCount} ${cartItemCount === 1 ? 'Product' : 'Products'}`}
        actions={
          <button
            type="button"
            onClick={() => navigate('/customer/products')}
            className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
          >
            <ArrowLeft className="w-4 h-4" />
            <span>Continue Browsing</span>
          </button>
        }
      />

      {/* Post-Review Submission Banner */}
      {orderSubmittedInfo && (
        <div className="p-5 rounded-2xl bg-[#DCFCE7] border border-[#16A34A]/30 flex flex-col md:flex-row md:items-center justify-between gap-4 shadow-2xs">
          <div className="flex items-start gap-3">
            <div className="w-10 h-10 rounded-xl bg-[#16A34A] text-white flex items-center justify-center shrink-0">
              <PackageCheck className="w-5 h-5" />
            </div>
            <div className="text-xs sm:text-sm text-[#0F172A] space-y-1">
              <p className="font-bold text-[#15803D]">
                Order Submitted for Customer Confirmation ({orderSubmittedInfo.orders.map((o) => o.id).join(', ')})
              </p>
              <p className="text-[#0F172A]/80">
                No online payment is processed at cart stage. Please verify the 6-digit OTP on the OTP Confirmations screen to confirm your purchase.
              </p>
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-2 shrink-0">
            <button
              type="button"
              onClick={() => navigate('/customer/orders')}
              className="px-3.5 py-2 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
            >
              View My Orders
            </button>
            <button
              type="button"
              onClick={() => navigate('/customer/confirmations')}
              className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] cursor-pointer"
            >
              <ShieldCheck className="w-4 h-4" />
              <span>Go to OTP Confirmations</span>
            </button>
          </div>
        </div>
      )}

      {cartError && (
        <div className="p-4 rounded-2xl bg-[#FEE2E2] border border-[#DC2626]/20 text-xs text-[#DC2626] font-semibold flex items-center gap-2">
          <AlertCircle className="w-4 h-4 shrink-0" />
          <span>{cartError}</span>
        </div>
      )}

      {cartLoading ? (
        <div className="bg-white border border-[#E2E8F0] rounded-2xl p-10 flex items-center justify-center gap-2.5 text-sm text-[#64748B]">
          <Loader2 className="w-5 h-5 animate-spin text-[#0F766E]" />
          <span>Loading your shopping cart...</span>
        </div>
      ) : cartItems.length === 0 ? (
        <CustomerEmptyState
          icon={ShoppingCart}
          title="Your Cart Is Empty"
          description="Browse fresh raw agricultural harvests, pulses, oil seeds, and commercial crops to add items to your cart."
          actionLabel="Continue Browsing Products"
          onAction={() => navigate('/customer/products')}
        />
      ) : (
        <div className="grid grid-cols-1 xl:grid-cols-3 gap-6 items-start">
          {/* Cart Items List */}
          <div className="xl:col-span-2 space-y-4">
            {cartItems.map(({ cartKey, productId, sellerType, quantity, product, lineTotal }) => {
              const itemActionKey = cartKey || productId;
              const resolvedSellerType = sellerType || product.sellerType || 'Vendor';
              return (
              <article
                key={itemActionKey}
                className="bg-white rounded-2xl border border-[#E2E8F0] p-4 sm:p-5 shadow-2xs flex flex-col sm:flex-row gap-4 sm:items-center justify-between"
              >
                <div className="flex items-start sm:items-center gap-4 min-w-0 flex-1">
                  <div className="w-24 h-24 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] overflow-hidden shrink-0">
                    <img
                      src={resolveProductImage(product)}
                      alt={product.name}
                      loading="lazy"
                      decoding="async"
                      onError={(e) => {
                        const fallback = resolveProductImage({ ...product, image: null, imageUrl: null });
                        if (e.currentTarget.src !== fallback && !e.currentTarget.dataset.fallbackApplied) {
                          e.currentTarget.dataset.fallbackApplied = '1';
                          e.currentTarget.src = fallback;
                        }
                      }}
                      className="w-full h-full object-cover"
                    />
                  </div>

                  <div className="min-w-0 space-y-1.5">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="text-[11px] font-bold uppercase tracking-wider text-[#0F766E]">
                        {product.category}
                      </span>
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30">
                        {resolvedSellerType}
                      </span>
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-semibold bg-[#F8FAFC] border border-[#E2E8F0] text-[#0F172A]">
                        Lot {product.batchCode}
                      </span>
                    </div>

                    <h3 className="text-sm sm:text-base font-bold text-[#0F172A] truncate">
                      {product.name}
                    </h3>

                    <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-xs text-[#64748B]">
                      <span className="inline-flex items-center gap-1 font-semibold text-[#0F172A]">
                        <Store className="w-3.5 h-3.5 text-[#0F766E]" />
                        {product.sellerName || `Verified ${resolvedSellerType}`}
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <Award className="w-3.5 h-3.5 text-[#0F766E]" />
                        {product.qualityGrade}
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <MapPin className="w-3.5 h-3.5 text-[#14B8A6]" />
                        {product.location}{product.state ? `, ${product.state}` : ''}
                      </span>
                    </div>

                    <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-xs pt-0.5">
                      <span className="text-[#64748B]">
                        Available:{' '}
                        <strong className="text-[#0F172A]">
                          {product.availableQuantity} {product.unit}
                        </strong>
                      </span>
                      <span className="text-[#64748B]">
                        Unit Price:{' '}
                        <strong className="text-[#0F766E]">
                          {formatCurrency(product.price)} / {product.unit}
                        </strong>
                      </span>
                    </div>
                  </div>
                </div>

                {/* Quantity Controls, Line Total & Remove */}
                <div className="flex sm:flex-col items-center sm:items-end justify-between gap-3 pt-3 sm:pt-0 border-t sm:border-t-0 border-[#E2E8F0] shrink-0">
                  <div className="text-left sm:text-right">
                    <span className="text-[11px] text-[#64748B] block">Total Price</span>
                    <strong className="text-base sm:text-lg font-extrabold text-[#0F766E]">
                      {formatCurrency(lineTotal)}
                    </strong>
                  </div>

                  <div className="flex items-center gap-2">
                    <div className="flex items-center gap-1.5 px-2 py-1 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0]">
                      <button
                        type="button"
                        onClick={() => updateCartQuantity(itemActionKey, quantity - 1)}
                        disabled={quantity <= 1}
                        aria-label={`Decrease quantity of ${product.name}`}
                        className="w-7 h-7 rounded-lg bg-white border border-[#E2E8F0] text-[#0F766E] flex items-center justify-center hover:bg-[#CCFBF1] disabled:opacity-40 cursor-pointer"
                      >
                        <Minus className="w-3.5 h-3.5" />
                      </button>

                      <span className="min-w-[44px] text-center text-xs font-bold text-[#0F172A]">
                        {quantity} {product.unit}
                      </span>

                      <button
                        type="button"
                        onClick={() => updateCartQuantity(itemActionKey, quantity + 1)}
                        disabled={quantity >= product.availableQuantity}
                        aria-label={`Increase quantity of ${product.name}`}
                        className="w-7 h-7 rounded-lg bg-white border border-[#E2E8F0] text-[#0F766E] flex items-center justify-center hover:bg-[#CCFBF1] disabled:opacity-40 cursor-pointer"
                      >
                        <Plus className="w-3.5 h-3.5" />
                      </button>
                    </div>

                    <button
                      type="button"
                      onClick={() => removeFromCart(itemActionKey)}
                      aria-label={`Remove ${product.name} from cart`}
                      title="Remove Product"
                      className="p-2 rounded-xl border border-red-200 text-[#DC2626] hover:bg-[#FEE2E2] transition-colors cursor-pointer"
                    >
                      <Trash2 className="w-4 h-4" />
                    </button>
                  </div>
                </div>
              </article>
              );
            })}
          </div>

          {/* Right Column: Order Summary */}
          <aside className="bg-white rounded-2xl border border-[#E2E8F0] p-4 shadow-2xs space-y-3 sticky top-20">
            <div className="pb-2 border-b border-[#E2E8F0]">
              <h2 className="text-base font-bold text-[#0F172A]">Cart Order Summary</h2>
            </div>

            <div className="space-y-2 text-xs">
              <div className="flex items-center justify-between text-[#64748B]">
                <span>Selected Products</span>
                <strong className="text-[#0F172A]">{cartItemCount}</strong>
              </div>
              <div className="flex items-center justify-between text-[#64748B]">
                <span>Total Units Ordered</span>
                <strong className="text-[#0F172A]">{cartTotalUnits}</strong>
              </div>
              <div className="pt-2 border-t border-[#E2E8F0] flex items-center justify-between text-sm font-extrabold text-[#0F766E]">
                <span>Estimated Total</span>
                <span>{formatCurrency(cartSubtotal)}</span>
              </div>
            </div>

            <div className="px-3 py-2 rounded-xl bg-[#CCFBF1]/35 border border-[#14B8A6]/30 text-xs font-semibold text-[#0F766E] flex items-center gap-1.5">
              <ShieldCheck className="w-3.5 h-3.5 shrink-0" />
              <span>Order confirmation via OTP</span>
            </div>

            <div className="space-y-2 pt-1">
              <button
                type="button"
                onClick={() => setIsReviewOpen(true)}
                className="w-full inline-flex items-center justify-center gap-2 px-4 py-2.5 rounded-xl text-xs sm:text-sm font-bold bg-[#0F766E] text-white hover:bg-[#115E59] shadow-xs transition-colors cursor-pointer"
              >
                <ClipboardCheck className="w-4 h-4" />
                <span>Review Order</span>
              </button>

              <button
                type="button"
                onClick={() => navigate('/customer/products')}
                className="w-full inline-flex items-center justify-center gap-2 px-4 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-[#F8FAFC] text-[#0F172A] hover:bg-[#CCFBF1]/50 hover:text-[#0F766E] transition-colors cursor-pointer"
              >
                <ArrowLeft className="w-3.5 h-3.5" />
                <span>Continue Browsing</span>
              </button>
            </div>
          </aside>
        </div>
      )}

      {/* Review Order Modal (No Online Payment Gateway) */}
      <CustomerModal
        isOpen={isReviewOpen}
        onClose={() => setIsReviewOpen(false)}
        title="Review Purchase Order"
        subtitle="Verify items, quality grades, and delivery location before creating order confirmation requests"
        size="lg"
        footer={
          <div className="flex flex-wrap items-center justify-between w-full gap-3">
            <span className="text-xs text-[#64748B]">
              Order Total:{' '}
              <strong className="text-sm font-extrabold text-[#0F766E]">
                {formatCurrency(cartSubtotal)}
              </strong>
            </span>
            <div className="flex items-center gap-2">
              <button
                type="button"
                onClick={() => setIsReviewOpen(false)}
                className="px-4 py-2 text-xs font-semibold rounded-xl border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
              >
                Back to Cart
              </button>
              <button
                type="button"
                disabled={checkoutLoading}
                onClick={handleConfirmReviewOrder}
                className="inline-flex items-center gap-1.5 px-4 py-2 text-xs font-bold rounded-xl bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 cursor-pointer"
              >
                {checkoutLoading ? (
                  <Loader2 className="w-4 h-4 animate-spin" />
                ) : (
                  <PackageCheck className="w-4 h-4" />
                )}
                <span>{checkoutLoading ? 'Submitting...' : 'Submit Order for OTP Verification'}</span>
              </button>
            </div>
          </div>
        }
      >
        <div className="space-y-5 text-xs">
          {checkoutError && (
            <div className="p-3 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/20 text-[#DC2626] font-semibold flex items-center gap-2">
              <AlertCircle className="w-4 h-4 shrink-0" />
              <span>{checkoutError}</span>
            </div>
          )}

          {/* Customer Information */}
          <div className="p-3.5 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] flex flex-wrap items-center justify-between gap-3">
            <div className="flex items-center gap-2">
              <UserCheck className="w-4 h-4 text-[#0F766E]" />
              <div>
                <span className="text-[11px] text-[#64748B] block">Customer</span>
                <strong className="text-[#0F172A]">{profile.fullName || 'Customer'}</strong>
              </div>
            </div>
            <div>
              <span className="text-[11px] text-[#64748B] block">Customer ID</span>
              <span className="font-mono font-semibold text-[#0F172A]">{profile.customerId || '—'}</span>
            </div>
            <div>
              <span className="text-[11px] text-[#64748B] block">Contact</span>
              <span className="font-semibold text-[#0F172A]">{profile.mobileNumber || '—'}</span>
            </div>
          </div>

          {/* Delivery Address Selection */}
          <div className="space-y-2">
            <div className="flex items-center justify-between gap-2">
              <label className="font-bold text-[#0F172A] flex items-center gap-1.5">
                <MapPin className="w-4 h-4 text-[#0F766E]" />
                Select Delivery Address
              </label>
              <button
                type="button"
                onClick={() => setIsAddAddressOpen(true)}
                className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg text-[11px] font-bold bg-[#CCFBF1]/60 text-[#0F766E] border border-[#14B8A6]/40 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
              >
                <Plus className="w-3.5 h-3.5" />
                <span>Add Delivery Address</span>
              </button>
            </div>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              {(profile.deliveryAddresses || []).map((addr) => {
                const active = addr.id === selectedAddressObj?.id;
                return (
                  <button
                    key={addr.id}
                    type="button"
                    onClick={() => setSelectedAddressId(addr.id)}
                    className={`p-3 rounded-xl border text-left transition-all cursor-pointer ${
                      active
                        ? 'bg-[#CCFBF1]/40 border-[#0F766E] ring-1 ring-[#0F766E]'
                        : 'bg-[#F8FAFC] border-[#E2E8F0] hover:border-[#14B8A6]'
                    }`}
                  >
                    <div className="flex items-center justify-between gap-2 mb-1">
                      <span className="font-bold text-[#0F172A]">{addr.label}</span>
                      {addr.isDefault && (
                        <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#0F766E] text-white">
                          Default
                        </span>
                      )}
                    </div>
                    <p className="text-[#64748B]">{addr.addressLine}</p>
                    <p className="text-[#0F172A] font-medium mt-0.5">
                      {addr.district}, {addr.state} - {addr.pinCode}
                    </p>
                  </button>
                );
              })}
            </div>
          </div>

          {/* Itemized Review Grouped by Seller */}
          <div className="space-y-3">
            {sellerGroups.map((group) => (
              <div key={group.groupKey} className="rounded-xl border border-[#E2E8F0] overflow-hidden">
                <div className="px-3.5 py-2 bg-[#F8FAFC] border-b border-[#E2E8F0] flex items-center justify-between gap-2">
                  <div className="flex items-center gap-2">
                    <Store className="w-3.5 h-3.5 text-[#0F766E]" />
                    <span className="font-bold text-[#0F172A]">{group.sellerName}</span>
                    <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                      {group.sellerType}
                    </span>
                  </div>
                  <span className="font-bold text-[#0F766E]">
                    Seller Subtotal: {formatCurrency(group.subtotal)}
                  </span>
                </div>
                <table className="w-full text-left border-collapse">
                  <thead>
                    <tr className="bg-[#CCFBF1]/35 border-b border-[#E2E8F0] text-[#0F766E]">
                      <th className="px-3.5 py-2 font-bold">Product</th>
                      <th className="px-3.5 py-2 font-bold uppercase">Grade &amp; Origin</th>
                      <th className="px-3.5 py-2 font-bold uppercase">Qty</th>
                      <th className="px-3.5 py-2 font-bold uppercase text-right">Unit Price</th>
                      <th className="px-3.5 py-2 font-bold uppercase text-right">Total</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-[#E2E8F0]">
                    {group.items.map(({ cartKey, productId, quantity, product, lineTotal }) => (
                      <tr key={cartKey || productId}>
                        <td className="px-3.5 py-2.5 font-semibold text-[#0F172A]">
                          {product.name}
                        </td>
                        <td className="px-3.5 py-2.5">
                          <span className="block text-[#0F172A]">{product.qualityGrade}</span>
                          <span className="text-[11px] text-[#64748B]">
                            {product.location}{product.state ? `, ${product.state}` : ''}
                          </span>
                        </td>
                        <td className="px-3.5 py-2.5 font-semibold">
                          {quantity} {product.unit}
                        </td>
                        <td className="px-3.5 py-2.5 text-right">
                          {formatCurrency(product.price)}
                        </td>
                        <td className="px-3.5 py-2.5 text-right font-bold text-[#0F766E]">
                          {formatCurrency(lineTotal)}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ))}
          </div>

          {/* Direct Seller Payment Method & Details */}
          <VendorPaymentSelector
            vendorGroups={sellerGroups}
            paymentOptionsByVendor={paymentOptionsByVendor}
            paymentOptionsByFarmer={paymentOptionsByFarmer}
            paymentOptionsByMiddleman={paymentOptionsByMiddleman}
            isMixedCart={isMixedCart}
            paymentOptionsLoading={paymentOptionsLoading}
            paymentOptionsNotice={paymentOptionsNotice}
            selections={paymentSelections}
            errors={paymentErrors}
            onChangeSelection={(groupKey, nextVal) => {
              setPaymentSelections((prev) => ({
                ...prev,
                [groupKey]: {
                  ...(prev[groupKey] || {}),
                  ...nextVal,
                },
              }));
              setPaymentErrors((prev) => {
                if (!prev[groupKey]) return prev;
                const copy = { ...prev };
                delete copy[groupKey];
                return copy;
              });
            }}
          />
        </div>
      </CustomerModal>

      <AddDeliveryAddressModal
        isOpen={isAddAddressOpen}
        onClose={() => setIsAddAddressOpen(false)}
        defaultRecipientName={profile.fullName || ''}
        defaultContactNumber={profile.mobileNumber || ''}
        onSave={async (payload) => {
          const created = await addDeliveryAddress(payload);
          if (created?.id) {
            setSelectedAddressId(created.id);
          }
        }}
      />
    </div>
  );
}

export default MyCart;
