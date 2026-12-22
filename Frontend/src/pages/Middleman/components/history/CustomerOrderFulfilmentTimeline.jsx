import React from 'react';
import { Clock } from 'lucide-react';
import OrderFulfillmentPipeline from '../../../customer/components/OrderFulfillmentPipeline';

export const MIDDLEMAN_PIPELINE_STEPS = [
  'New',
  'Confirmed',
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];

export const VALID_MIDDLEMAN_FULFILMENT_TRANSITIONS = {
  Confirmed: 'Processing',
  Processing: 'Packed',
  Packed: 'Shipped',
  Shipped: 'Delivered',
  Delivered: 'Completed',
};

export function normalizeMiddlemanPipelineStatus(status) {
  const raw = String(status || '').trim();
  const lower = raw.toLowerCase();
  if (!lower || lower === 'pending' || lower === 'new') return 'New';
  if (lower === 'accepted' || lower === 'confirmed') return 'Confirmed';
  if (lower === 'processing') return 'Processing';
  if (lower === 'packed') return 'Packed';
  if (lower === 'dispatched' || lower === 'shipped') return 'Shipped';
  if (lower === 'delivered') return 'Delivered';
  if (lower === 'completed') return 'Completed';
  if (lower === 'cancelled') return 'Cancelled';
  if (lower === 'rejected') return 'Rejected';
  return raw;
}

export default function CustomerOrderFulfilmentTimeline({
  currentStatus,
  timeline = [],
  cancellationReason = '',
}) {
  const normalizedStatus = normalizeMiddlemanPipelineStatus(currentStatus);
  const isCancelled = normalizedStatus === 'Cancelled' || normalizedStatus === 'Rejected';
  const terminalLabel =
    normalizedStatus === 'Rejected' ? 'Order Rejected' : 'Order Cancelled';
  const currentIdx = isCancelled
    ? -1
    : Math.max(0, MIDDLEMAN_PIPELINE_STEPS.indexOf(normalizedStatus));

  const normalizedTimeline = (Array.isArray(timeline) ? timeline : []).map((entry) => ({
    ...entry,
    status: normalizeMiddlemanPipelineStatus(entry?.status),
  }));

  return (
    <div className="space-y-2.5">
      <OrderFulfillmentPipeline
        steps={MIDDLEMAN_PIPELINE_STEPS}
        currentIdx={currentIdx}
        orderStatus={normalizedStatus}
        timeline={normalizedTimeline}
        isCancelled={isCancelled}
        terminalLabel={terminalLabel}
        cancellationReason={cancellationReason}
      />

      {normalizedTimeline.length > 0 && (
        <div className="p-3 rounded-xl border border-[#E2E8F0] bg-white space-y-2">
          <h4 className="text-xs font-bold text-[#0F172A] flex items-center gap-1.5">
            <Clock className="w-3.5 h-3.5 text-[#0F766E]" />
            Chronological Status History
          </h4>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-x-4 gap-y-1.5">
            {normalizedTimeline.map((log, i) => (
              <div
                key={`${log.status}-${i}`}
                className="flex flex-wrap items-center justify-between gap-1.5 text-xs py-1 border-b border-[#E2E8F0]/70"
              >
                <div className="flex items-center gap-2 min-w-0">
                  <span className="px-2 py-0.5 rounded-md bg-[#CCFBF1] text-[#0F766E] font-bold text-[11px] shrink-0">
                    {log.status}
                  </span>
                  <span className="text-[#0F172A] font-medium truncate">{log.note}</span>
                </div>
                <span className="text-[11px] font-mono text-[#64748B] shrink-0">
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
