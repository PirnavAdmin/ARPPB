import { Clock } from 'lucide-react';
import OrderFulfillmentPipeline from '../../customer/components/OrderFulfillmentPipeline';

const PIPELINE_STEPS = [
  'New',
  'Confirmed',
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];

function normalizePipelineStatus(status) {
  const raw = String(status || '').trim();
  const lower = raw.toLowerCase();
  if (lower === 'pending' || lower === 'new') return 'New';
  if (lower === 'accepted' || lower === 'confirmed') return 'Confirmed';
  if (lower === 'processing') return 'Processing';
  if (lower === 'packed') return 'Packed';
  if (lower === 'dispatched' || lower === 'shipped') return 'Shipped';
  if (lower === 'delivered') return 'Delivered';
  if (lower === 'completed') return 'Completed';
  if (lower === 'cancelled') return 'Cancelled';
  if (lower === 'rejected') return 'Rejected';
  return raw || 'New';
}

export default function OrderStatusTimeline({ currentStatus, timeline = [], cancellationReason = '' }) {
  const normalizedStatus = normalizePipelineStatus(currentStatus);
  const isCancelled = normalizedStatus === 'Cancelled' || normalizedStatus === 'Rejected';
  const terminalLabel =
    normalizedStatus === 'Rejected' ? 'Order Rejected' : 'Cancelled — Stock Restored';
  const currentIdx = isCancelled ? -1 : Math.max(0, PIPELINE_STEPS.indexOf(normalizedStatus));

  const normalizedTimeline = (Array.isArray(timeline) ? timeline : []).map((entry) => ({
    ...entry,
    status: normalizePipelineStatus(entry?.status),
  }));

  return (
    <div className="space-y-4">
      <OrderFulfillmentPipeline
        steps={PIPELINE_STEPS}
        currentIdx={currentIdx}
        orderStatus={normalizedStatus}
        timeline={normalizedTimeline}
        isCancelled={isCancelled}
        terminalLabel={terminalLabel}
        cancellationReason={cancellationReason}
      />

      {/* Detailed Audit Log */}
      {timeline.length > 0 && (
        <div className="p-4 rounded-xl border border-brand-border bg-brand-surface space-y-2.5">
          <h4 className="text-xs font-bold text-brand-text flex items-center gap-1.5">
            <Clock className="w-3.5 h-3.5 text-brand-primary" />
            Chronological Status History
          </h4>
          <div className="space-y-2">
            {timeline.map((log, i) => (
              <div
                key={i}
                className="flex flex-col sm:flex-row sm:items-center justify-between gap-1 text-xs py-1.5 border-b last:border-b-0 border-brand-border"
              >
                <div className="flex items-center gap-2">
                  <span className="px-2 py-0.5 rounded-md bg-brand-light text-brand-primary font-bold text-[11px]">
                    {log.status}
                  </span>
                  <span className="text-brand-text font-medium">{log.note}</span>
                </div>
                <span className="text-[11px] font-mono text-brand-muted">
                  {log.timestamp}
                </span>
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
