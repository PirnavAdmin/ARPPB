import { X, Download, Printer, ShieldCheck, Sprout } from 'lucide-react';
import { toPng } from 'html-to-image';
import { jsPDF } from 'jspdf';
import { formatCurrency } from '../../../utils/formatCurrency';
import { resolveProductImage } from '../data/productImageResolver';

export async function exportInvoiceElementToPdf(element, filename = 'ARPPB_Invoice.pdf') {
  if (!element) throw new Error('Invoice element not found for PDF export.');
  const imgData = await toPng(element, {
    pixelRatio: 2,
    backgroundColor: '#ffffff',
    cacheBust: true,
  });
  const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a4' });
  const pageWidth = pdf.internal.pageSize.getWidth();
  const pageHeight = pdf.internal.pageSize.getHeight();
  const rect = element.getBoundingClientRect();
  const imgWidth = pageWidth;
  const imgHeight = rect.width > 0 ? (rect.height * imgWidth) / rect.width : pageHeight;

  let heightLeft = imgHeight;
  let position = 0;
  pdf.addImage(imgData, 'PNG', 0, position, imgWidth, imgHeight);
  heightLeft -= pageHeight;

  while (heightLeft > 0) {
    position = heightLeft - imgHeight;
    pdf.addPage();
    pdf.addImage(imgData, 'PNG', 0, position, imgWidth, imgHeight);
    heightLeft -= pageHeight;
  }

  pdf.save(filename);
}

function resolveDocumentTitle(order) {
  const sellerType = String(order?.sellerType || 'Vendor').toLowerCase();
  const hasGstin = Boolean(String(order?.sellerGstin || order?.gstin || '').trim());
  const taxTotal =
    Number(order?.taxAmount || 0) +
    Number(order?.cgstAmount || 0) +
    Number(order?.sgstAmount || 0) +
    Number(order?.igstAmount || 0);
  const isVerifiedExempt =
    order?.isTaxExempt === true ||
    String(order?.taxClassification || '').toLowerCase() === 'exempt' ||
    String(order?.taxClassification || '').toLowerCase() === 'nil';

  if (sellerType === 'farmer') {
    return 'FARMER SALE RECEIPT';
  }
  if (hasGstin && taxTotal > 0) {
    return 'GST TAX INVOICE';
  }
  if (hasGstin && isVerifiedExempt) {
    return 'BILL OF SUPPLY';
  }
  return 'COMMERCIAL RECEIPT';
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

  const docTitle = resolveDocumentTitle(order);
  const sellerType = order.sellerType || 'Vendor';
  const orderCode = order.orderId || order.saleCode || order.id || 'ORDER';
  const docRef = `DOC-${orderCode}`;
  const items = Array.isArray(order.items) && order.items.length > 0
    ? order.items
    : [
        {
          id: order.id,
          productName: order.product || order.productName || 'Agricultural Produce',
          quantity: order.quantity || 1,
          unit: order.unit || 'Unit',
          unitPrice: order.unitPrice || 0,
          lineTotal: order.totalAmount || 0,
          imageUrl: order.imageUrl || order.productImage || '',
          hsnCode: order.hsnCode || '',
        },
      ];

  const cgst = Number(order.cgstAmount || 0);
  const sgst = Number(order.sgstAmount || 0);
  const igst = Number(order.igstAmount || 0);
  const grandTotal = Number(order.totalAmount || 0);
  const subtotal = Number(order.subtotalAmount || Math.max(0, grandTotal - cgst - sgst - igst));

  return (
    <div
      className={
        offscreen
          ? 'fixed -left-[99999px] top-0 w-[840px] pointer-events-none bg-white'
          : 'fixed inset-0 z-50 flex items-center justify-center bg-black/55 backdrop-blur-xs p-3 sm:p-6 overflow-y-auto print:bg-white print:p-0'
      }
    >
      <style>{`
        @media print {
          body * { visibility: hidden !important; }
          #arppb-invoice-print-root, #arppb-invoice-print-root * { visibility: visible !important; }
          #arppb-invoice-print-root { position: absolute !important; left: 0 !important; top: 0 !important; width: 100% !important; }
        }
      `}</style>
      <div
        id="arppb-invoice-print-root"
        className="bg-white w-full max-w-4xl rounded-2xl shadow-2xl border border-[#E2E8F0] overflow-hidden my-auto print:shadow-none print:border-0 print:rounded-none"
      >
        {/* Top Action Bar (hidden when printing) */}
        <div className="flex items-center justify-between px-5 py-3.5 bg-[#0F766E] text-white print:hidden">
          <div className="flex items-center gap-2">
            <Sprout className="w-5 h-5 text-[#FDE68A]" />
            <span className="font-bold text-sm tracking-wide">ARPPB Invoice Preview — {docRef}</span>
          </div>
          <div className="flex items-center gap-2">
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
              className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-bold bg-[#FDE68A] text-[#14532D] hover:bg-[#FCD34D] transition-colors cursor-pointer disabled:opacity-60"
            >
              <Download className="w-3.5 h-3.5" />
              <span>{isDownloading ? 'Saving PDF...' : 'Download PDF'}</span>
            </button>
            <button
              type="button"
              onClick={onClose}
              aria-label="Close invoice preview"
              className="p-1.5 rounded-lg hover:bg-white/15 transition-colors cursor-pointer"
            >
              <X className="w-4 h-4" />
            </button>
          </div>
        </div>

        {/* A4 Invoice Body */}
        <div id="arppb-invoice-body" className="p-6 sm:p-8 space-y-6 text-[#0F172A] bg-white">
          {/* Header */}
          <div className="flex flex-col sm:flex-row sm:items-start justify-between gap-4 pb-5 border-b-2 border-[#14532D]">
            <div>
              <div className="flex items-center gap-2.5">
                <div className="w-9 h-9 rounded-xl bg-[#14532D] text-[#FDE68A] flex items-center justify-center font-extrabold text-sm">
                  AR
                </div>
                <div>
                  <h2 className="text-xl font-extrabold tracking-tight text-[#14532D]">ARPPB</h2>
                  <p className="text-[11px] font-medium text-[#0F766E] uppercase tracking-wider">
                    Agricultural Marketplace &amp; Supply Chain
                  </p>
                </div>
              </div>
            </div>

            <div className="sm:text-right space-y-1">
              <span className="inline-block px-3 py-1 rounded-full text-xs font-bold bg-[#ECFDF5] text-[#14532D] border border-[#A7F3D0]">
                {docTitle}
              </span>
              <p className="text-xs text-[#64748B]">
                Document Ref: <span className="font-mono font-semibold text-[#0F172A]">{docRef}</span>
              </p>
              <p className="text-xs text-[#64748B]">
                Order ID: <span className="font-mono font-semibold text-[#0F172A]">{orderCode}</span>
              </p>
              <p className="text-xs text-[#64748B]">
                Date: <span className="font-medium text-[#0F172A]">{order.orderDate || order.createdAt || '—'}</span>
              </p>
            </div>
          </div>

          {/* Seller & Customer Cards */}
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-1">
              <p className="text-[11px] font-bold uppercase tracking-wider text-[#0F766E]">
                Sold By ({sellerType})
              </p>
              <p className="text-sm font-bold text-[#0F172A]">{order.sellerName || `Verified ${sellerType}`}</p>
              {order.sellerAddress && <p className="text-xs text-[#475569]">{order.sellerAddress}</p>}
              {order.sellerGstin && (
                <p className="text-xs font-mono text-[#0F172A]">GSTIN: {order.sellerGstin}</p>
              )}
            </div>

            <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-1">
              <p className="text-[11px] font-bold uppercase tracking-wider text-[#0F766E]">
                Billed &amp; Delivered To
              </p>
              <p className="text-sm font-bold text-[#0F172A]">
                {customerProfile?.fullName || order.customerName || 'ARPPB Customer'}
              </p>
              <p className="text-xs text-[#475569]">
                {order.deliveryAddress || customerProfile?.address || '—'}
              </p>
              {(customerProfile?.state || customerProfile?.pinCode) && (
                <p className="text-xs text-[#64748B]">
                  {[customerProfile?.district, customerProfile?.state, customerProfile?.pinCode].filter(Boolean).join(', ')}
                </p>
              )}
            </div>
          </div>

          {/* Items Table */}
          <div className="overflow-x-auto border border-[#E2E8F0] rounded-xl">
            <table className="w-full text-left border-collapse">
              <thead>
                <tr className="bg-[#14532D] text-white text-[11px] uppercase tracking-wider">
                  <th className="py-2.5 px-3">Product</th>
                  <th className="py-2.5 px-3 text-center">HSN</th>
                  <th className="py-2.5 px-3 text-center">Qty</th>
                  <th className="py-2.5 px-3 text-right">Unit Price</th>
                  <th className="py-2.5 px-3 text-right">Amount</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E8F0] text-xs">
                {items.map((item, idx) => {
                  const thumb = resolveProductImage({
                    productName: item.productName,
                    category: item.category || order.category || '',
                    imageUrl: item.imageUrl || item.productImage || '',
                    image: item.image || '',
                  });
                  return (
                    <tr key={item.id || idx} className="hover:bg-[#F8FAFC]">
                      <td className="py-3 px-3">
                        <div className="flex items-center gap-3">
                          <div className="w-14 h-14 rounded-lg border border-[#E2E8F0] bg-[#F8FAFC] overflow-hidden shrink-0 flex items-center justify-center">
                            {thumb ? (
                              <img
                                src={thumb}
                                alt={item.productName}
                                className="w-full h-full object-cover"
                                onError={(e) => {
                                  const fallback = resolveProductImage({
                                    productName: item.productName,
                                    category: item.category || order.category || '',
                                    image: null,
                                    imageUrl: null,
                                  });
                                  if (fallback && e.currentTarget.src !== fallback) {
                                    e.currentTarget.src = fallback;
                                  } else {
                                    e.currentTarget.style.display = 'none';
                                  }
                                }}
                              />
                            ) : (
                              <Sprout className="w-5 h-5 text-[#0F766E]" />
                            )}
                          </div>
                          <div>
                            <p className="font-semibold text-[#0F172A]">{item.productName}</p>
                            {item.batchCode && (
                              <p className="text-[11px] text-[#64748B] font-mono">Lot: {item.batchCode}</p>
                            )}
                          </div>
                        </div>
                      </td>
                      <td className="py-3 px-3 text-center font-mono text-[#64748B]">
                        {item.hsnCode || 'N/A'}
                      </td>
                      <td className="py-3 px-3 text-center font-semibold whitespace-nowrap">
                        {item.quantity} {item.unit || ''}
                      </td>
                      <td className="py-3 px-3 text-right tabular-nums whitespace-nowrap">
                        {formatCurrency(item.unitPrice)}
                      </td>
                      <td className="py-3 px-3 text-right font-bold text-[#0F766E] tabular-nums whitespace-nowrap">
                        {formatCurrency(item.lineTotal)}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>

          {/* Payment & Amount Summary */}
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4 pt-2">
            <div className="p-4 rounded-xl bg-[#ECFDF5]/60 border border-[#A7F3D0] space-y-1.5 text-xs">
              <div className="flex items-center gap-1.5 font-bold text-[#14532D]">
                <ShieldCheck className="w-4 h-4 text-[#0F766E]" />
                <span>Payment Details</span>
              </div>
              <p>
                Method: <span className="font-semibold">{order.paymentMethod || order.paymentTerms || '—'}</span>
              </p>
              <p>
                Status: <span className="font-semibold">{order.paymentStatus || 'Pending'}</span>
              </p>
              {order.transactionReference && (
                <p>
                  UTR / Ref: <span className="font-mono font-semibold">{order.transactionReference}</span>
                </p>
              )}
            </div>

            <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-1.5 text-xs">
              <div className="flex justify-between">
                <span className="text-[#64748B]">Subtotal</span>
                <span className="font-semibold tabular-nums">{formatCurrency(subtotal)}</span>
              </div>
              {cgst > 0 && (
                <div className="flex justify-between">
                  <span className="text-[#64748B]">CGST</span>
                  <span className="tabular-nums">{formatCurrency(cgst)}</span>
                </div>
              )}
              {sgst > 0 && (
                <div className="flex justify-between">
                  <span className="text-[#64748B]">SGST</span>
                  <span className="tabular-nums">{formatCurrency(sgst)}</span>
                </div>
              )}
              {igst > 0 && (
                <div className="flex justify-between">
                  <span className="text-[#64748B]">IGST</span>
                  <span className="tabular-nums">{formatCurrency(igst)}</span>
                </div>
              )}
              <div className="flex justify-between pt-2 border-t border-[#CBD5E1] text-sm font-extrabold text-[#14532D]">
                <span>Grand Total</span>
                <span className="tabular-nums">{formatCurrency(grandTotal)}</span>
              </div>
            </div>
          </div>

          {/* Footer */}
          <div className="pt-4 border-t border-[#E2E8F0] flex flex-col sm:flex-row items-center justify-between gap-2 text-[11px] text-[#64748B]">
            <p>Thank you for shopping with ARPPB Agricultural Marketplace.</p>
            <p className="font-semibold text-[#14532D]">Original for Recipient</p>
          </div>
        </div>
      </div>
    </div>
  );
}

export default CustomerInvoicePreviewModal;
