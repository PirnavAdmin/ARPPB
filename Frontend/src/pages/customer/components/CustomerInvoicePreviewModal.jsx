import { X, Download, Printer, ShieldCheck, Sprout } from 'lucide-react';
import { formatCurrency } from '../../../utils/formatCurrency';
import { resolveProductImage } from '../data/productImageResolver';
import { amountToIndianWords } from '../utils/amountInWords';
import {
  buildInvoicePaymentModel,
  formatInvoiceDate,
  inferSellerType,
  resolveInvoiceDocumentTitle,
} from '../utils/customerInvoiceHelper';
import { exportInvoiceElementToPdf } from '../utils/customerInvoicePdf';

export { exportInvoiceElementToPdf };

const PAYMENT_BADGE_STYLES = {
  paid: 'bg-[#DCFCE7] text-[#15803D] border-[#16A34A]/30',
  partial: 'bg-[#FFEDD5] text-[#C2410C] border-[#EA580C]/30',
  pending_verification: 'bg-[#FEF3C7] text-[#B45309] border-[#D97706]/30',
  pending: 'bg-[#FEF9C3] text-[#854D0E] border-[#CA8A04]/30',
  rejected: 'bg-[#FEE2E2] text-[#B91C1C] border-[#DC2626]/30',
  cod: 'bg-[#E3EBD6] text-[#094C3D] border-[#094C3D]/25',
};

const ATTEMPT_STATUS_STYLES = {
  verified: 'bg-[#DCFCE7] text-[#15803D] border-[#16A34A]/25',
  pending_verification: 'bg-[#FEF3C7] text-[#B45309] border-[#D97706]/25',
  rejected: 'bg-[#FEE2E2] text-[#B91C1C] border-[#DC2626]/25',
  pending: 'bg-[#FEF9C3] text-[#854D0E] border-[#CA8A04]/25',
};

function WheatIllustration() {
  return (
    <svg
      viewBox="0 0 120 64"
      fill="none"
      xmlns="http://www.w3.org/2000/svg"
      className="w-24 h-12 shrink-0 opacity-85"
      aria-hidden="true"
    >
      <path d="M60 58V10" stroke="#D6ED92" strokeWidth="2" strokeLinecap="round" />
      <path d="M36 56C40 42 46 30 56 20" stroke="#D6ED92" strokeWidth="1.4" strokeLinecap="round" opacity="0.55" />
      <path d="M84 56C80 42 74 30 64 20" stroke="#D6ED92" strokeWidth="1.4" strokeLinecap="round" opacity="0.55" />
      {/* Left wheat grains */}
      <ellipse cx="52" cy="18" rx="4" ry="7.5" transform="rotate(-32 52 18)" fill="#D6ED92" opacity="0.92" />
      <ellipse cx="50" cy="29" rx="4.2" ry="8" transform="rotate(-34 50 29)" fill="#D6ED92" opacity="0.82" />
      <ellipse cx="48" cy="40" rx="4.2" ry="8" transform="rotate(-36 48 40)" fill="#D6ED92" opacity="0.72" />
      {/* Right wheat grains */}
      <ellipse cx="68" cy="18" rx="4" ry="7.5" transform="rotate(32 68 18)" fill="#D6ED92" opacity="0.92" />
      <ellipse cx="70" cy="29" rx="4.2" ry="8" transform="rotate(34 70 29)" fill="#D6ED92" opacity="0.82" />
      <ellipse cx="72" cy="40" rx="4.2" ry="8" transform="rotate(36 72 40)" fill="#D6ED92" opacity="0.72" />
      {/* Top grain & delicate awns */}
      <ellipse cx="60" cy="9" rx="3.4" ry="6.2" fill="#D6ED92" />
      <path d="M60 3L58 0M60 3L62 0M44 12L38 8M76 12L82 8" stroke="#D6ED92" strokeWidth="1" strokeLinecap="round" opacity="0.6" />
      {/* Side decorative stalks */}
      <ellipse cx="26" cy="42" rx="3" ry="6" transform="rotate(-48 26 42)" fill="#D6ED92" opacity="0.35" />
      <ellipse cx="94" cy="42" rx="3" ry="6" transform="rotate(48 94 42)" fill="#D6ED92" opacity="0.35" />
      <circle cx="14" cy="34" r="1.5" fill="#D6ED92" opacity="0.4" />
      <circle cx="106" cy="34" r="1.5" fill="#D6ED92" opacity="0.4" />
    </svg>
  );
}

export function CustomerInvoicePreviewModal({
  isOpen,
  order,
  customerProfile,
  onClose,
  onDownloadPdf,
  isDownloading = false,
  offscreen = false,
}) {
  if (!isOpen || !order) return null;

  const docTitle = resolveInvoiceDocumentTitle(order);
  const sellerType = inferSellerType(order);
  const orderCode = order.orderId || order.saleCode || order.id || 'ORDER';
  const displayOrderCode = order.displayOrderId || orderCode;
  const docRef = `DOC-${orderCode}`;
  const invoiceDate = formatInvoiceDate(order.orderDate || order.createdAt || order.purchaseDate);

  const items =
    Array.isArray(order.items) && order.items.length > 0
      ? order.items
      : [
          {
            id: order.id,
            productName: order.product || order.productName || 'Agricultural Produce',
            category: order.category || '',
            cropVariety: order.cropVariety || '',
            batchCode: order.batchReference || '',
            quantity: order.quantity ?? 1,
            unit: order.unit || '',
            unitPrice: order.unitPrice ?? 0,
            pricePerUnit: order.unitPrice ?? 0,
            lineTotal: order.totalAmount ?? 0,
            imageUrl: order.imageUrl || order.productImage || '',
            image: order.image || '',
            hsnCode: order.hsnCode || '',
          },
        ];

  const payment = buildInvoicePaymentModel(order);
  const grandTotalWords = amountToIndianWords(payment.grandTotal);

  const customerName = customerProfile?.fullName || order.customerName || '—';
  const billingAddress =
    order.billingAddress ||
    customerProfile?.address ||
    order.deliveryAddress ||
    '—';
  const deliveryAddress =
    order.deliveryAddress ||
    customerProfile?.address ||
    '—';
  const combinedAddrLower = `${billingAddress} ${deliveryAddress}`.toLowerCase();
  const locationLine = [
    customerProfile?.district &&
    !combinedAddrLower.includes(String(customerProfile.district).trim().toLowerCase())
      ? customerProfile.district
      : '',
    customerProfile?.state &&
    !combinedAddrLower.includes(String(customerProfile.state).trim().toLowerCase())
      ? customerProfile.state
      : '',
    customerProfile?.pinCode &&
    !combinedAddrLower.includes(String(customerProfile.pinCode).trim().toLowerCase())
      ? `PIN ${customerProfile.pinCode}`
      : '',
  ]
    .filter(Boolean)
    .join(', ');

  return (
    <div
      className={
        offscreen
          ? 'fixed -left-[99999px] top-0 w-[820px] pointer-events-none bg-[#FBFAF1]'
          : 'fixed inset-0 z-50 flex items-center justify-center bg-black/55 backdrop-blur-xs p-3 sm:p-6 overflow-y-auto print:bg-[#FBFAF1] print:p-0'
      }
    >
      <style>{`
        @media print {
          body * { visibility: hidden !important; }
          #arppb-invoice-print-root, #arppb-invoice-print-root * { visibility: visible !important; }
          #arppb-invoice-print-root { position: absolute !important; left: 0 !important; top: 0 !important; width: 100% !important; background: #FBFAF1 !important; }
        }
      `}</style>
      <div
        id="arppb-invoice-print-root"
        className="bg-[#FBFAF1] w-full max-w-[820px] rounded-2xl shadow-2xl border border-[#E3EBD6] overflow-hidden my-auto print:shadow-none print:border-0 print:rounded-none"
      >
        {/* Top Action Bar (hidden when printing & excluded from exported PDF) */}
        {!offscreen && (
          <div className="flex items-center justify-between px-5 py-3 bg-[#094C3D] text-white print:hidden border-b border-white/10">
            <div className="flex items-center gap-2 min-w-0">
              <Sprout className="w-4.5 h-4.5 text-[#D6ED92] shrink-0" />
              <span className="font-semibold text-xs sm:text-sm tracking-wide truncate">
                {docTitle} &bull; {displayOrderCode}
              </span>
            </div>
            <div className="flex items-center gap-2 shrink-0">
              <button
                type="button"
                onClick={() => window.print()}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-white/15 hover:bg-white/25 transition-colors cursor-pointer"
              >
                <Printer className="w-3.5 h-3.5" />
                <span>Print</span>
              </button>
              <button
                type="button"
                onClick={() => onDownloadPdf?.(order)}
                disabled={isDownloading}
                className="inline-flex items-center gap-1.5 px-3.5 py-1.5 rounded-lg text-xs font-bold bg-[#D6ED92] text-[#094C3D] hover:bg-[#CBE57D] transition-colors cursor-pointer disabled:opacity-60"
              >
                <Download className="w-3.5 h-3.5" />
                <span>{isDownloading ? 'Generating PDF...' : 'Download PDF'}</span>
              </button>
              <button
                type="button"
                onClick={onClose}
                aria-label="Close invoice"
                className="p-1.5 rounded-lg hover:bg-white/15 transition-colors cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>
          </div>
        )}

        {/* Premium Green A4 Invoice Body */}
        <div
          id={offscreen ? 'arppb-invoice-offscreen-body' : 'arppb-invoice-body'}
          className="bg-[#FBFAF1] text-[#112E32] font-sans"
          style={{ fontFamily: "'Inter', 'Segoe UI', Arial, sans-serif" }}
        >
          {/* 1. Full-Width Dark Green Header */}
          <div
            data-pdf-block="header"
            data-pdf-bg="#094C3D"
            className="bg-[#094C3D] text-white px-6 py-4 rounded-t-xl flex items-center justify-between gap-4"
            style={{
              backgroundColor: '#094C3D',
              color: '#FFFFFF',
              WebkitPrintColorAdjust: 'exact',
              printColorAdjust: 'exact',
            }}
          >
            <div className="flex items-center gap-3 min-w-0">
              <div
                className="w-11 h-11 rounded-xl flex items-center justify-center font-extrabold text-base tracking-tight shrink-0"
                style={{
                  backgroundColor: '#0D5E4C',
                  border: '1px solid rgba(214, 237, 146, 0.55)',
                  color: '#D6ED92',
                }}
              >
                AR
              </div>
              <div className="min-w-0">
                <h2 className="text-[26px] font-extrabold tracking-tight leading-none" style={{ color: '#FFFFFF' }}>
                  ARPPB
                </h2>
                <p
                  className="text-[11px] font-semibold tracking-wider uppercase mt-1 leading-tight"
                  style={{ color: '#D6ED92' }}
                >
                  Agricultural Marketplace &amp; Supply Chain
                </p>
              </div>
            </div>

            <div className="flex items-center justify-center shrink-0">
              <WheatIllustration />
            </div>

            <div className="text-right shrink-0">
              <p className="text-base font-extrabold tracking-wide uppercase leading-tight" style={{ color: '#FFFFFF' }}>
                {docTitle}
              </p>
              <p className="text-xs font-medium mt-1" style={{ color: '#D6ED92' }}>
                Date: <span className="font-bold" style={{ color: '#FFFFFF' }}>{invoiceDate}</span>
              </p>
            </div>
          </div>

          <div className="px-5 py-3.5 space-y-3" style={{ backgroundColor: '#FBFAF1' }}>
            {/* 2. Order Meta Strip + Seller & Customer Cards */}
            <div data-pdf-block="meta" className="space-y-3">
              <div
                className="grid grid-cols-2 sm:grid-cols-4 gap-3 rounded-xl px-4 py-2.5 text-xs"
                style={{ backgroundColor: '#EBF1E0', border: '1px solid #C9D8B4' }}
              >
                <div>
                  <span className="block text-[10px] font-bold uppercase tracking-wider text-[#415B60]">
                    Order ID
                  </span>
                  <span className="font-mono font-bold text-[#094C3D]">{displayOrderCode}</span>
                </div>
                <div>
                  <span className="block text-[10px] font-bold uppercase tracking-wider text-[#415B60]">
                    Invoice / Doc Ref
                  </span>
                  <span className="font-mono font-bold text-[#112E32]">{docRef}</span>
                </div>
                <div>
                  <span className="block text-[10px] font-bold uppercase tracking-wider text-[#415B60]">
                    Invoice Date
                  </span>
                  <span className="font-semibold text-[#112E32]">{invoiceDate}</span>
                </div>
                <div>
                  <span className="block text-[10px] font-bold uppercase tracking-wider text-[#415B60]">
                    Order Status
                  </span>
                  <span className="font-bold text-[#094C3D]">{order.orderStatus || '—'}</span>
                </div>
              </div>

              <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
                <div className="p-3.5 rounded-xl bg-white border border-[#E3EBD6] space-y-1">
                  <div className="flex items-center justify-between gap-2">
                    <p className="text-[10px] font-extrabold uppercase tracking-wider text-[#094C3D]">
                      Sold By
                    </p>
                    <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#E3EBD6] text-[#094C3D]">
                      {sellerType}
                    </span>
                  </div>
                  <p className="text-[13.5px] font-bold text-[#112E32]">
                    {order.sellerName || `Verified ${sellerType}`}
                  </p>
                  {(order.sellerAddress || order.sellerLocation) && (
                    <p className="text-[11.5px] text-[#415B60] leading-snug">
                      {order.sellerAddress || order.sellerLocation}
                    </p>
                  )}
                  {order.sellerGstin && (
                    <p className="text-[11px] font-mono font-semibold text-[#112E32]">
                      GSTIN: {order.sellerGstin}
                    </p>
                  )}
                </div>

                <div className="p-3.5 rounded-xl bg-white border border-[#E3EBD6] space-y-1">
                  <p className="text-[10px] font-extrabold uppercase tracking-wider text-[#094C3D]">
                    Billed &amp; Delivered To
                  </p>
                  <p className="text-[13.5px] font-bold text-[#112E32]">{customerName}</p>
                  {billingAddress !== deliveryAddress && (
                    <p className="text-[11px] text-[#415B60] leading-snug">
                      <strong className="text-[#112E32]">Billing:</strong> {billingAddress}
                    </p>
                  )}
                  <p className="text-[11.5px] text-[#415B60] leading-snug">
                    {billingAddress !== deliveryAddress && (
                      <strong className="text-[#112E32]">Delivery: </strong>
                    )}
                    {deliveryAddress}
                  </p>
                  {locationLine && (
                    <p className="text-[11px] font-medium text-[#415B60]">{locationLine}</p>
                  )}
                </div>
              </div>
            </div>

            {/* 3. Product Details Table */}
            <div
              data-pdf-block="table"
              data-pdf-table-key="products"
              className="rounded-xl border border-[#E3EBD6] bg-white overflow-hidden"
            >
              <div
                data-pdf-thead="products"
                data-pdf-bg="#E3EBD6"
                className="grid grid-cols-12 items-center text-[11px] font-extrabold uppercase tracking-wider px-3.5 py-2.5"
                style={{ backgroundColor: '#E3EBD6', color: '#094C3D', borderBottom: '1px solid #C9D8B4' }}
              >
                <div className="col-span-5">Product</div>
                <div className="col-span-2 text-center">HSN</div>
                <div className="col-span-1 text-center">Quantity</div>
                <div className="col-span-2 text-right">Unit Price</div>
                <div className="col-span-2 text-right">Amount</div>
              </div>

              <div className="divide-y divide-[#E3EBD6]">
                {items.map((item, idx) => {
                  const itemPayload = {
                    productName: item.productName || order.product || '',
                    category: item.category || order.category || '',
                    cropVariety: item.cropVariety || order.cropVariety || '',
                    imageUrl: item.imageUrl || item.productImage || '',
                    image: item.image || '',
                  };
                  const thumb = resolveProductImage(itemPayload);
                  const qtyDisplay = `${item.quantity ?? 0} ${item.unit || ''}`.trim();
                  const unitPrice = item.unitPrice ?? item.pricePerUnit ?? 0;
                  const lineTotal = item.lineTotal ?? Number(item.quantity || 0) * Number(unitPrice || 0);

                  return (
                    <div
                      key={item.id || idx}
                      data-pdf-row
                      className="grid grid-cols-12 items-center px-3.5 py-2.5 bg-white text-xs gap-2"
                    >
                      <div className="col-span-5 flex items-center gap-2.5 min-w-0">
                        <div className="w-11 h-11 rounded-lg border border-[#E3EBD6] bg-[#FBFAF1] overflow-hidden shrink-0 flex items-center justify-center">
                          <img
                            src={thumb}
                            alt={item.productName || 'Product'}
                            className="w-full h-full object-cover"
                            onError={(e) => {
                              if (e.currentTarget.dataset.fallbackApplied) return;
                              e.currentTarget.dataset.fallbackApplied = '1';
                              e.currentTarget.src = resolveProductImage({
                                ...itemPayload,
                                image: null,
                                imageUrl: null,
                              });
                            }}
                          />
                        </div>
                        <div className="min-w-0">
                          <p className="font-bold text-[#112E32] leading-snug break-words">
                            {item.productName || 'Agricultural Produce'}
                          </p>
                          {(item.batchCode || order.batchReference) && (
                            <p className="text-[10px] font-mono text-[#415B60] mt-0.5">
                              Lot: {item.batchCode || order.batchReference}
                            </p>
                          )}
                        </div>
                      </div>
                      <div className="col-span-2 text-center font-mono text-[11px] text-[#415B60]">
                        {item.hsnCode || 'N/A'}
                      </div>
                      <div className="col-span-1 text-center font-semibold text-[#112E32] text-[11px] whitespace-nowrap">
                        {qtyDisplay}
                      </div>
                      <div className="col-span-2 text-right font-medium text-[#112E32] tabular-nums whitespace-nowrap">
                        {formatCurrency(unitPrice)}
                      </div>
                      <div className="col-span-2 text-right font-bold text-[#094C3D] tabular-nums whitespace-nowrap">
                        {formatCurrency(lineTotal)}
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>

            {/* 4 & 5. Payment Details (Left) + Dark Green Amount Summary (Right) — Indivisible */}
            <div data-pdf-block="payment-summary" className="grid grid-cols-1 md:grid-cols-12 gap-3.5 items-stretch">
              {/* Left: Payment Details */}
              <div className="md:col-span-6 rounded-xl bg-white border border-[#E3EBD6] p-4 flex flex-col justify-between gap-2.5 text-xs">
                <div className="space-y-2.5">
                  <div className="flex items-center justify-between gap-2 pb-2 border-b border-[#E3EBD6]">
                    <div className="flex items-center gap-1.5 font-extrabold text-[#094C3D] uppercase tracking-wider text-[11px]">
                      <ShieldCheck className="w-4 h-4 text-[#094C3D]" />
                      <span>Payment Details</span>
                    </div>
                  </div>

                  <div className="flex flex-wrap gap-1.5">
                    {payment.badges.map((b, i) => (
                      <span
                        key={`${b.label}-${i}`}
                        className={`inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[10px] font-extrabold border tracking-wide ${
                          PAYMENT_BADGE_STYLES[b.variant] || PAYMENT_BADGE_STYLES.pending
                        }`}
                      >
                        <span className="w-1.5 h-1.5 rounded-full bg-current opacity-85" />
                        {b.label}
                      </span>
                    ))}
                  </div>

                  <div className="space-y-1.5 pt-1">
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-[#415B60]">Payment Method</span>
                      <span className="font-bold text-[#112E32] text-right">{payment.paymentMethodLabel}</span>
                    </div>
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-[#415B60]">Payment Type</span>
                      <span className="font-semibold text-[#112E32] text-right">{payment.paymentType}</span>
                    </div>
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-[#415B60]">Payment Date</span>
                      <span className="font-semibold text-[#112E32] text-right">
                        {formatInvoiceDate(payment.paymentDate)}
                      </span>
                    </div>
                    {!payment.isCod && (
                      <div className="flex items-center justify-between gap-2">
                        <span className="text-[#415B60]">Latest UTR Number</span>
                        <span className="font-mono font-bold text-[#112E32] text-right">
                          {payment.latestUtrMasked || 'Unavailable'}
                        </span>
                      </div>
                    )}
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-[#415B60]">Verification Status</span>
                      <span className="font-bold text-[#094C3D] text-right">{payment.verificationStatus}</span>
                    </div>
                    {payment.paymentDataUnavailable && (
                      <p className="mt-1.5 px-2.5 py-1.5 rounded-lg bg-[#FEF3C7] border border-[#D97706]/30 text-[10px] text-[#92400E] leading-snug">
                        Live payment summary was unavailable from the server when this invoice was generated. Unavailable balances are marked with —.
                      </p>
                    )}
                  </div>
                </div>
              </div>

              {/* Right: Dark Green Rounded Amount Summary Box */}
              <div
                className="md:col-span-6 rounded-xl p-4 flex flex-col justify-between gap-2 text-xs"
                style={{ backgroundColor: '#094C3D', color: '#FFFFFF' }}
              >
                <div className="space-y-1.5">
                  <p className="text-[11px] font-extrabold uppercase tracking-wider text-[#D6ED92] pb-1.5 border-b border-white/15">
                    Amount Summary
                  </p>
                  <div className="flex justify-between gap-2 pt-0.5">
                    <span className="text-white/80">Subtotal</span>
                    <span className="font-semibold tabular-nums whitespace-nowrap">
                      {formatCurrency(payment.subtotal)}
                    </span>
                  </div>
                  {payment.deliveryCharges > 0 && (
                    <div className="flex justify-between gap-2">
                      <span className="text-white/80">Delivery Charges</span>
                      <span className="font-semibold tabular-nums whitespace-nowrap">
                        {formatCurrency(payment.deliveryCharges)}
                      </span>
                    </div>
                  )}
                  {payment.discountAmount > 0 && (
                    <div className="flex justify-between gap-2">
                      <span className="text-white/80">Discount</span>
                      <span className="font-semibold text-[#D6ED92] tabular-nums whitespace-nowrap">
                        -{formatCurrency(payment.discountAmount)}
                      </span>
                    </div>
                  )}
                  {payment.cgst > 0 && (
                    <div className="flex justify-between gap-2">
                      <span className="text-white/80">CGST</span>
                      <span className="font-semibold tabular-nums whitespace-nowrap">
                        {formatCurrency(payment.cgst)}
                      </span>
                    </div>
                  )}
                  {payment.sgst > 0 && (
                    <div className="flex justify-between gap-2">
                      <span className="text-white/80">SGST</span>
                      <span className="font-semibold tabular-nums whitespace-nowrap">
                        {formatCurrency(payment.sgst)}
                      </span>
                    </div>
                  )}
                  {payment.igst > 0 && (
                    <div className="flex justify-between gap-2">
                      <span className="text-white/80">IGST</span>
                      <span className="font-semibold tabular-nums whitespace-nowrap">
                        {formatCurrency(payment.igst)}
                      </span>
                    </div>
                  )}
                  {payment.totalTax > 0 && payment.cgst === 0 && payment.sgst === 0 && payment.igst === 0 && (
                    <div className="flex justify-between gap-2">
                      <span className="text-white/80">Tax</span>
                      <span className="font-semibold tabular-nums whitespace-nowrap">
                        {formatCurrency(payment.totalTax)}
                      </span>
                    </div>
                  )}
                  <div className="flex justify-between gap-2">
                    <span className="text-white/80">Paid Amount (Verified)</span>
                    <span className="font-semibold tabular-nums whitespace-nowrap">
                      {payment.hasPaidField ? formatCurrency(payment.paidAmountVerified) : '—'}
                    </span>
                  </div>
                  {payment.pendingVerificationAmount != null && payment.pendingVerificationAmount > 0 && (
                    <div className="flex justify-between gap-2">
                      <span className="text-[#FDE68A]">Pending Verification</span>
                      <span className="font-semibold text-[#FDE68A] tabular-nums whitespace-nowrap">
                        {formatCurrency(payment.pendingVerificationAmount)}
                      </span>
                    </div>
                  )}
                  <div className="flex justify-between gap-2">
                    <span className="text-white/80">Remaining Balance</span>
                    <span className="font-semibold tabular-nums whitespace-nowrap">
                      {payment.hasRemainingField && payment.remainingBalance != null
                        ? formatCurrency(payment.remainingBalance)
                        : '—'}
                    </span>
                  </div>
                  <div className="flex justify-between gap-2">
                    <span className="text-white/80">Available to Pay</span>
                    <span className="font-semibold text-[#D6ED92] tabular-nums whitespace-nowrap">
                      {payment.hasAvailableField && payment.availableToPay != null
                        ? formatCurrency(payment.availableToPay)
                        : '—'}
                    </span>
                  </div>
                </div>

                <div className="flex items-baseline justify-between gap-2 pt-2.5 mt-1 border-t border-white/25">
                  <span className="text-xs font-extrabold uppercase tracking-wider text-[#D6ED92]">
                    Grand Total
                  </span>
                  <span className="text-lg font-extrabold text-white tabular-nums whitespace-nowrap">
                    {formatCurrency(payment.grandTotal)}
                  </span>
                </div>
              </div>
            </div>

            {/* 6. Payment History Table */}
            <div
              data-pdf-block="table"
              data-pdf-table-key="payments"
              className="rounded-xl border border-[#E3EBD6] bg-white overflow-hidden"
            >
              <div
                data-pdf-table-title
                className="px-3.5 py-2 bg-white border-b border-[#E3EBD6] flex items-center justify-between"
              >
                <p className="text-[11px] font-extrabold uppercase tracking-wider text-[#094C3D]">
                  Payment History
                </p>
                {payment.hasHistory && (
                  <span className="text-[10px] font-semibold text-[#415B60]">
                    {payment.history.length} {payment.history.length === 1 ? 'attempt' : 'attempts'}
                  </span>
                )}
              </div>

              <div
                data-pdf-thead="payments"
                data-pdf-bg="#E3EBD6"
                className="grid grid-cols-12 items-center text-[10.5px] font-extrabold uppercase tracking-wider px-3.5 py-2"
                style={{ backgroundColor: '#E3EBD6', color: '#094C3D', borderBottom: '1px solid #C9D8B4' }}
              >
                <div className="col-span-2">Payment Date</div>
                <div className="col-span-2">Method</div>
                <div className="col-span-3">UTR Number</div>
                <div className="col-span-3 text-center">Verification Status</div>
                <div className="col-span-2 text-right">Amount</div>
              </div>

              {payment.hasHistory ? (
                <div className="divide-y divide-[#E3EBD6]">
                  {payment.history.map((att) => (
                    <div
                      key={att.key}
                      data-pdf-row
                      className="grid grid-cols-12 items-center px-3.5 py-2 text-[11px] bg-white gap-1"
                    >
                      <div className="col-span-2 font-medium text-[#112E32]">
                        {formatInvoiceDate(att.date)}
                      </div>
                      <div className="col-span-2 font-semibold text-[#112E32]">
                        {att.methodLabel}
                      </div>
                      <div className="col-span-3 font-mono text-[#415B60]">
                        {att.isCod ? 'Not Required' : att.utrMasked || '—'}
                      </div>
                      <div className="col-span-3 text-center">
                        <span
                          className={`inline-block px-2 py-0.5 rounded-full text-[9.5px] font-bold border ${
                            ATTEMPT_STATUS_STYLES[att.bucket] || ATTEMPT_STATUS_STYLES.pending
                          }`}
                        >
                          {att.statusLabel}
                        </span>
                        {att.bucket === 'rejected' && att.rejectionReason && (
                          <p className="text-[9.5px] text-[#B91C1C] mt-0.5 leading-tight">
                            {att.rejectionReason}
                          </p>
                        )}
                      </div>
                      <div className="col-span-2 text-right font-bold text-[#112E32] tabular-nums whitespace-nowrap">
                        {att.amount != null ? formatCurrency(att.amount) : '—'}
                      </div>
                    </div>
                  ))}
                </div>
              ) : (
                <div
                  data-pdf-empty
                  className="px-3.5 py-3 text-[11px] text-[#415B60] bg-white text-center"
                >
                  {payment.isCod
                    ? 'Cash on Delivery order — online UTR payment attempts are not required.'
                    : 'Detailed payment attempt history is unavailable from the server for this order.'}
                </div>
              )}
            </div>

            {/* 7. Grand Total in Words */}
            <div
              data-pdf-block="words"
              data-pdf-bg="#EBF1E0"
              className="rounded-xl px-4 py-2.5 flex flex-col sm:flex-row sm:items-center justify-between gap-1"
              style={{ backgroundColor: '#EBF1E0', border: '1px solid #C9D8B4', borderLeft: '4px solid #094C3D' }}
            >
              <span className="text-[10.5px] font-extrabold uppercase tracking-wider text-[#094C3D] shrink-0">
                Grand Total in Words
              </span>
              <span className="text-xs font-bold text-[#112E32] sm:text-right">
                {grandTotalWords}
              </span>
            </div>

            {/* HTML Footer (preview & browser Print only; PDF exporter stamps footer on every page) */}
            <div className="pt-3 border-t border-[#E3EBD6] flex flex-col sm:flex-row items-center justify-between gap-2 text-[11px] text-[#415B60]">
              <p>Thank you for shopping with ARPPB Agricultural Marketplace.</p>
              <p className="font-bold text-[#094C3D]">Original for Recipient</p>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}

export default CustomerInvoicePreviewModal;
