import { useEffect, useState } from 'react';
import { toast } from 'sonner';
import { CustomerInvoicePreviewModal } from '../../components/CustomerInvoicePreviewModal';
import { exportInvoiceElementToPdf } from '../../utils/customerInvoicePdf';
import {
  buildSafeInvoiceFilename,
  enrichOrderWithPaymentsForInvoice,
} from '../../utils/customerInvoiceHelper';
import { fetchCustomerOrderById } from '../../../../services/customer/customerOrderService';
import { mapBackendOrderToUiOrder } from '../../data/customerDtoAdapter';

export default function InvoicePreview({ order, customerProfile, onClose }) {
  const [downloading, setDownloading] = useState(false);
  const [enrichedOrder, setEnrichedOrder] = useState(order);

  useEffect(() => {
    let cancelled = false;
    setEnrichedOrder(order);
    if (!order) return () => {};

    const enrich = async () => {
      let merged = order;
      const lookupKey = order.orderId || order.id;
      if (lookupKey) {
        try {
          const dto = await fetchCustomerOrderById(lookupKey);
          if (dto) {
            const mapped = mapBackendOrderToUiOrder(dto);
            merged = {
              ...order,
              ...mapped,
              displayOrderId: mapped?.displayOrderId || order?.displayOrderId || null,
              items:
                Array.isArray(mapped?.items) && mapped.items.length > 0
                  ? mapped.items
                  : order?.items || [],
            };
          }
        } catch {
          // Keep current order payload if fresh fetch fails
        }
      }
      try {
        const finalOrder = await enrichOrderWithPaymentsForInvoice(merged);
        if (!cancelled) setEnrichedOrder(finalOrder);
      } catch {
        if (!cancelled) setEnrichedOrder(merged);
      }
    };

    enrich();
    return () => {
      cancelled = true;
    };
  }, [order]);

  if (!order) return null;

  const handleDownloadPdf = async () => {
    setDownloading(true);
    try {
      const targetEl = document.getElementById('arppb-invoice-body');
      const code =
        enrichedOrder?.displayOrderId ||
        enrichedOrder?.orderId ||
        enrichedOrder?.id ||
        'POS';
      if (!targetEl) {
        toast.error('Invoice preview is not ready for export.');
        return;
      }
      await exportInvoiceElementToPdf(targetEl, buildSafeInvoiceFilename(code));
    } catch (err) {
      toast.error(err?.message || 'Failed to download invoice PDF.');
    } finally {
      setDownloading(false);
    }
  };

  return (
    <CustomerInvoicePreviewModal
      isOpen={Boolean(order)}
      order={enrichedOrder || order}
      customerProfile={customerProfile}
      onClose={onClose}
      onDownloadPdf={handleDownloadPdf}
      isDownloading={downloading}
    />
  );
}
