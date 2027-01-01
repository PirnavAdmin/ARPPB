import { Truck, MapPin, ArrowRight } from 'lucide-react';

const STEPS = ['Packed', 'Shipped', 'Out for Delivery', 'Delivered'];

function getStepIndex(status) {
  const s = String(status || '').toLowerCase();
  if (s.includes('deliver')) return 3;
  if (s.includes('out for')) return 2;
  if (s.includes('ship') || s.includes('dispatch') || s.includes('transit')) return 1;
  if (s.includes('pack')) return 0;
  return -1;
}

export default function DashboardLiveTracking({ orders = [], onTrackOrder }) {
  const activeOrder = orders.find((o) => {
    const s = String(o?.orderStatus || o?.fulfilmentStatus || '').toLowerCase();
    return (
      s.includes('pack') ||
      s.includes('ship') ||
      s.includes('dispatch') ||
      s.includes('transit') ||
      s.includes('out for')
    );
  });

  if (!activeOrder) return null;

  const statusText = activeOrder.orderStatus || activeOrder.fulfilmentStatus || 'In Transit';
  const stepIdx = Math.max(0, getStepIndex(statusText));

  return (
    <section
      className="bg-white rounded-2xl border border-[#14B8A6]/30 p-4 shadow-xs space-y-3"
      aria-label="Live Order Tracking"
    >
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2.5">
          <div className="w-9 h-9 rounded-xl bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
            <Truck className="w-5 h-5" />
          </div>
          <div>
            <div className="flex items-center gap-2">
              <h2 className="text-sm sm:text-base font-bold text-[#0F172A]">Live Order Tracking</h2>
              <span className="px-2 py-0.5 rounded-full text-[11px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                {activeOrder.id}
              </span>
            </div>
            <p className="text-xs text-[#64748B] flex items-center gap-1 mt-0.5">
              <MapPin className="w-3.5 h-3.5 text-[#0F766E]" />
              <span>Status: <strong className="text-[#0F172A]">{statusText}</strong></span>
              {activeOrder.estimatedArrival && (
                <span className="ml-2">• ETA: {activeOrder.estimatedArrival}</span>
              )}
            </p>
          </div>
        </div>

        <button
          type="button"
          onClick={() => onTrackOrder?.(activeOrder)}
          className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] text-xs font-bold transition-colors cursor-pointer"
        >
          <span>Track Order</span>
          <ArrowRight className="w-3.5 h-3.5" />
        </button>
      </div>

      {/* Animated Progress Bar */}
      <div className="grid grid-cols-4 gap-2 pt-1">
        {STEPS.map((label, idx) => {
          const done = idx <= stepIdx;
          return (
            <div key={label} className="space-y-1">
              <div className="h-1.5 rounded-full bg-[#E2E8F0] overflow-hidden">
                <div
                  className={`h-full rounded-full transition-all duration-500 ${
                    done ? 'w-full bg-[#0F766E]' : 'w-0'
                  }`}
                />
              </div>
              <div className={`text-[10px] sm:text-[11px] font-semibold truncate ${done ? 'text-[#0F766E]' : 'text-[#94A3B8]'}`}>
                {label}
              </div>
            </div>
          );
        })}
      </div>
    </section>
  );
}
