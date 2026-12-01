import { useState } from 'react';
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
import { formatCurrency } from '../../../utils/formatCurrency';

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
  } = useCustomer();

  const [isReviewOpen, setIsReviewOpen] = useState(false);
  const [selectedAddressId, setSelectedAddressId] = useState(() => {
    const def = (profile.deliveryAddresses || []).find((a) => a.isDefault);
    return def?.id || profile.deliveryAddresses?.[0]?.id || '';
  });
  const [orderSubmittedInfo, setOrderSubmittedInfo] = useState(null);

  const selectedAddressObj =
    (profile.deliveryAddresses || []).find((a) => a.id === selectedAddressId) ||
    profile.deliveryAddresses?.[0] ||
    null;

  const handleConfirmReviewOrder = async () => {
    const res = await placeOrdersFromCart(selectedAddressObj);
    if (res && res.success) {
      setIsReviewOpen(false);
      setOrderSubmittedInfo({
        orders: res.orders || [],
        otps: res.otps || [],
      });
    }
  };

  return (
    <div className="space-y-6">
      <CustomerPageHeader
        title="My Cart"
        subtitle="Review selected raw agricultural products, adjust order quantities against available stock, and submit orders for OTP confirmation."
        icon={ShoppingCart}
        badge={`${cartItemCount} ${cartItemCount === 1 ? 'Product' : 'Products'}`}
        actions={
          <button
            type="button"
            onClick={() => navigate('/customer/products')}
            className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-semibold bg-brand-light text-brand-primary border border-brand-secondary/30 hover:bg-brand-primary hover:text-white transition-colors cursor-pointer"
          >
            <ArrowLeft className="w-4 h-4" />
            <span>Continue Browsing</span>
          </button>
        }
      />

      {/* Post-Review Submission Banner */}
      {orderSubmittedInfo && (
        <div className="p-5 rounded-2xl bg-brand-success-light border border-brand-success/30 flex flex-col md:flex-row md:items-center justify-between gap-4 shadow-2xs">
          <div className="flex items-start gap-3">
            <div className="w-10 h-10 rounded-xl bg-brand-success text-white flex items-center justify-center shrink-0">
              <PackageCheck className="w-5 h-5" />
            </div>
            <div className="text-xs sm:text-sm text-brand-text space-y-1">
              <p className="font-bold text-[#15803D]">
                Order Submitted for Customer Confirmation ({orderSubmittedInfo.orders.map((o) => o.id).join(', ')})
              </p>
              <p className="text-brand-text/80">
                No online payment is processed at cart stage. Please verify the 6-digit OTP on the OTP Confirmations screen to confirm your purchase.
              </p>
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-2 shrink-0">
            <button
              type="button"
              onClick={() => navigate('/customer/orders')}
              className="px-3.5 py-2 rounded-xl text-xs font-semibold bg-white border border-brand-border text-brand-text hover:bg-brand-background cursor-pointer"
            >
              View My Orders
            </button>
            <button
              type="button"
              onClick={() => navigate('/customer/confirmations')}
              className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-brand-primary text-white hover:bg-brand-primary-dark cursor-pointer"
            >
              <ShieldCheck className="w-4 h-4" />
              <span>Go to OTP Confirmations</span>
            </button>
          </div>
        </div>
      )}

      {cartError && (
        <div className="p-4 rounded-2xl bg-brand-error-light border border-brand-error/20 text-xs text-brand-error font-semibold flex items-center gap-2">
          <AlertCircle className="w-4 h-4 shrink-0" />
          <span>{cartError}</span>
        </div>
      )}

      {cartLoading ? (
        <div className="bg-white border border-brand-border rounded-2xl p-10 flex items-center justify-center gap-2.5 text-sm text-brand-muted">
          <Loader2 className="w-5 h-5 animate-spin text-brand-primary" />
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
                className="bg-white rounded-2xl border border-brand-border p-4 sm:p-5 shadow-2xs flex flex-col sm:flex-row gap-4 sm:items-center justify-between"
              >
                <div className="flex items-start sm:items-center gap-4 min-w-0 flex-1">
                  <div className="w-24 h-24 rounded-xl border border-brand-border bg-brand-background overflow-hidden shrink-0">
                    <img
                      src={product.image}
                      alt={product.name}
                      className="w-full h-full object-cover"
                    />
                  </div>

                  <div className="min-w-0 space-y-1.5">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="text-[11px] font-bold uppercase tracking-wider text-brand-primary">
                        {product.category}
                      </span>
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-brand-light text-brand-primary border border-brand-secondary/30">
                        {resolvedSellerType}
                      </span>
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-semibold bg-brand-background border border-brand-border text-brand-text">
                        Lot {product.batchCode}
                      </span>
                    </div>

                    <h3 className="text-sm sm:text-base font-bold text-brand-text truncate">
                      {product.name}
                    </h3>

                    <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-xs text-brand-muted">
                      <span className="inline-flex items-center gap-1 font-semibold text-brand-text">
                        <Store className="w-3.5 h-3.5 text-brand-primary" />
                        {product.sellerName || `Verified ${resolvedSellerType}`}
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <Award className="w-3.5 h-3.5 text-brand-primary" />
                        {product.qualityGrade}
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <MapPin className="w-3.5 h-3.5 text-brand-secondary" />
                        {product.location}{product.state ? `, ${product.state}` : ''}
                      </span>
                    </div>

                    <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-xs pt-0.5">
                      <span className="text-brand-muted">
                        Available:{' '}
                        <strong className="text-brand-text">
                          {product.availableQuantity} {product.unit}
                        </strong>
                      </span>
                      <span className="text-brand-muted">
                        Unit Price:{' '}
                        <strong className="text-brand-primary">
                          {formatCurrency(product.price)} / {product.unit}
                        </strong>
                      </span>
                    </div>
                  </div>
                </div>

                {/* Quantity Controls, Line Total & Remove */}
                <div className="flex sm:flex-col items-center sm:items-end justify-between gap-3 pt-3 sm:pt-0 border-t sm:border-t-0 border-brand-border shrink-0">
                  <div className="text-left sm:text-right">
                    <span className="text-[11px] text-brand-muted block">Total Price</span>
                    <strong className="text-base sm:text-lg font-extrabold text-brand-primary">
                      {formatCurrency(lineTotal)}
                    </strong>
                  </div>

                  <div className="flex items-center gap-2">
                    <div className="flex items-center gap-1.5 px-2 py-1 rounded-xl bg-brand-background border border-brand-border">
                      <button
                        type="button"
                        onClick={() => updateCartQuantity(itemActionKey, quantity - 1)}
                        disabled={quantity <= 1}
                        aria-label={`Decrease quantity of ${product.name}`}
                        className="w-7 h-7 rounded-lg bg-white border border-brand-border text-brand-primary flex items-center justify-center hover:bg-brand-light disabled:opacity-40 cursor-pointer"
                      >
                        <Minus className="w-3.5 h-3.5" />
                      </button>

                      <span className="min-w-[44px] text-center text-xs font-bold text-brand-text">
                        {quantity} {product.unit}
                      </span>

                      <button
                        type="button"
                        onClick={() => updateCartQuantity(itemActionKey, quantity + 1)}
                        disabled={quantity >= product.availableQuantity}
                        aria-label={`Increase quantity of ${product.name}`}
                        className="w-7 h-7 rounded-lg bg-white border border-brand-border text-brand-primary flex items-center justify-center hover:bg-brand-light disabled:opacity-40 cursor-pointer"
                      >
                        <Plus className="w-3.5 h-3.5" />
                      </button>
                    </div>

                    <button
                      type="button"
                      onClick={() => removeFromCart(itemActionKey)}
                      aria-label={`Remove ${product.name} from cart`}
                      title="Remove Product"
                      className="p-2 rounded-xl border border-red-200 text-brand-error hover:bg-brand-error-light transition-colors cursor-pointer"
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
          <aside className="bg-white rounded-2xl border border-brand-border p-5 shadow-2xs space-y-4 sticky top-20">
            <div className="pb-3 border-b border-brand-border">
              <h2 className="text-base font-bold text-brand-text">Cart Order Summary</h2>
              <p className="text-xs text-brand-muted mt-0.5">
                Offline-settled agricultural procurement summary
              </p>
            </div>

            <div className="space-y-2.5 text-xs">
              <div className="flex items-center justify-between text-brand-muted">
                <span>Selected Products</span>
                <strong className="text-brand-text">{cartItemCount}</strong>
              </div>
              <div className="flex items-center justify-between text-brand-muted">
                <span>Total Units Ordered</span>
                <strong className="text-brand-text">{cartTotalUnits}</strong>
              </div>
              <div className="flex items-center justify-between text-brand-muted">
                <span>Online Payment Gateway</span>
                <span className="font-semibold text-brand-primary">Not Required</span>
              </div>
              <div className="pt-3 border-t border-brand-border flex items-center justify-between text-sm font-extrabold text-brand-primary">
                <span>Estimated Total</span>
                <span>{formatCurrency(cartSubtotal)}</span>
              </div>
            </div>

            <div className="p-3 rounded-xl bg-brand-light/35 border border-brand-secondary/30 text-[11px] text-brand-text space-y-1">
              <p className="font-bold text-brand-primary flex items-center gap-1.5">
                <ShieldCheck className="w-3.5 h-3.5" />
                OTP Confirmation Workflow
              </p>
              <p className="text-brand-muted">
                Reviewing and submitting creates purchase orders confirmed through a 6-digit OTP verification step without online card/UPI checkout.
              </p>
            </div>

            <div className="space-y-2 pt-1">
              <button
                type="button"
                onClick={() => setIsReviewOpen(true)}
                className="w-full inline-flex items-center justify-center gap-2 px-4 py-2.5 rounded-xl text-xs sm:text-sm font-bold bg-brand-primary text-white hover:bg-brand-primary-dark shadow-xs transition-colors cursor-pointer"
              >
                <ClipboardCheck className="w-4 h-4" />
                <span>Review Order</span>
              </button>

              <button
                type="button"
                onClick={() => navigate('/customer/products')}
                className="w-full inline-flex items-center justify-center gap-2 px-4 py-2 rounded-xl text-xs font-semibold border border-brand-border bg-brand-background text-brand-text hover:bg-brand-light/50 hover:text-brand-primary transition-colors cursor-pointer"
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
            <span className="text-xs text-brand-muted">
              Order Total:{' '}
              <strong className="text-sm font-extrabold text-brand-primary">
                {formatCurrency(cartSubtotal)}
              </strong>
            </span>
            <div className="flex items-center gap-2">
              <button
                type="button"
                onClick={() => setIsReviewOpen(false)}
                className="px-4 py-2 text-xs font-semibold rounded-xl border border-brand-border bg-white text-brand-text hover:bg-brand-background cursor-pointer"
              >
                Back to Cart
              </button>
              <button
                type="button"
                disabled={checkoutLoading}
                onClick={handleConfirmReviewOrder}
                className="inline-flex items-center gap-1.5 px-4 py-2 text-xs font-bold rounded-xl bg-brand-primary text-white hover:bg-brand-primary-dark disabled:opacity-50 cursor-pointer"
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
            <div className="p-3 rounded-xl bg-brand-error-light border border-brand-error/20 text-brand-error font-semibold flex items-center gap-2">
              <AlertCircle className="w-4 h-4 shrink-0" />
              <span>{checkoutError}</span>
            </div>
          )}

          {/* Customer Information */}
          <div className="p-3.5 rounded-xl bg-brand-background border border-brand-border flex flex-wrap items-center justify-between gap-3">
            <div className="flex items-center gap-2">
              <UserCheck className="w-4 h-4 text-brand-primary" />
              <div>
                <span className="text-[11px] text-brand-muted block">Customer</span>
                <strong className="text-brand-text">{profile.fullName || 'Customer'}</strong>
              </div>
            </div>
            <div>
              <span className="text-[11px] text-brand-muted block">Customer ID</span>
              <span className="font-mono font-semibold text-brand-text">{profile.customerId || '—'}</span>
            </div>
            <div>
              <span className="text-[11px] text-brand-muted block">Contact</span>
              <span className="font-semibold text-brand-text">{profile.mobileNumber || '—'}</span>
            </div>
          </div>

          {/* Delivery Address Selection */}
          <div className="space-y-2">
            <label className="font-bold text-brand-text flex items-center gap-1.5">
              <MapPin className="w-4 h-4 text-brand-primary" />
              Select Delivery Address
            </label>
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
                        ? 'bg-brand-light/40 border-brand-primary ring-1 ring-brand-primary'
                        : 'bg-brand-background border-brand-border hover:border-brand-secondary'
                    }`}
                  >
                    <div className="flex items-center justify-between gap-2 mb-1">
                      <span className="font-bold text-brand-text">{addr.label}</span>
                      {addr.isDefault && (
                        <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-brand-primary text-white">
                          Default
                        </span>
                      )}
                    </div>
                    <p className="text-brand-muted">{addr.addressLine}</p>
                    <p className="text-brand-text font-medium mt-0.5">
                      {addr.district}, {addr.state} - {addr.pinCode}
                    </p>
                  </button>
                );
              })}
            </div>
          </div>

          {/* Itemized Review Grouped by Seller */}
          <div className="space-y-3">
            {Object.entries(
              cartItems.reduce((groups, item) => {
                const sType = item.sellerType || item.product.sellerType || 'Vendor';
                const sName = item.product.sellerName || `Verified ${sType}`;
                const groupKey = `${sType}::${sName}`;
                if (!groups[groupKey]) {
                  groups[groupKey] = { sellerType: sType, sellerName: sName, items: [], subtotal: 0 };
                }
                groups[groupKey].items.push(item);
                groups[groupKey].subtotal += item.lineTotal;
                return groups;
              }, {})
            ).map(([groupKey, group]) => (
              <div key={groupKey} className="rounded-xl border border-brand-border overflow-hidden">
                <div className="px-3.5 py-2 bg-brand-background border-b border-brand-border flex items-center justify-between gap-2">
                  <div className="flex items-center gap-2">
                    <Store className="w-3.5 h-3.5 text-brand-primary" />
                    <span className="font-bold text-brand-text">{group.sellerName}</span>
                    <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-brand-light text-brand-primary">
                      {group.sellerType}
                    </span>
                  </div>
                  <span className="font-bold text-brand-primary">
                    Seller Subtotal: {formatCurrency(group.subtotal)}
                  </span>
                </div>
                <table className="w-full text-left border-collapse">
                  <thead>
                    <tr className="bg-brand-light/35 border-b border-brand-border text-brand-primary">
                      <th className="px-3.5 py-2 font-bold uppercase">Product</th>
                      <th className="px-3.5 py-2 font-bold uppercase">Grade &amp; Origin</th>
                      <th className="px-3.5 py-2 font-bold uppercase">Qty</th>
                      <th className="px-3.5 py-2 font-bold uppercase text-right">Unit Price</th>
                      <th className="px-3.5 py-2 font-bold uppercase text-right">Total</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-brand-border">
                    {group.items.map(({ cartKey, productId, quantity, product, lineTotal }) => (
                      <tr key={cartKey || productId}>
                        <td className="px-3.5 py-2.5 font-semibold text-brand-text">
                          {product.name}
                        </td>
                        <td className="px-3.5 py-2.5">
                          <span className="block text-brand-text">{product.qualityGrade}</span>
                          <span className="text-[11px] text-brand-muted">
                            {product.location}{product.state ? `, ${product.state}` : ''}
                          </span>
                        </td>
                        <td className="px-3.5 py-2.5 font-semibold">
                          {quantity} {product.unit}
                        </td>
                        <td className="px-3.5 py-2.5 text-right">
                          {formatCurrency(product.price)}
                        </td>
                        <td className="px-3.5 py-2.5 text-right font-bold text-brand-primary">
                          {formatCurrency(lineTotal)}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ))}
          </div>
        </div>
      </CustomerModal>
    </div>
  );
}

export default MyCart;
