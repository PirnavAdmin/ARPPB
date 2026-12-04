import { useRef, useState, useEffect, useCallback } from 'react';
import {
  ChevronLeft,
  ChevronRight,
  Clock,
  Truck,
  CheckCircle2,
  XCircle,
  Inbox,
  CheckCheck,
  Ban,
} from 'lucide-react';
import VendorStatCard from '../VendorStatCard';

export function OrderSummaryCarousel({
  existingCounts,
  managementCounts,
  activeFilter,
  onSelectFilter,
}) {
  const scrollRef = useRef(null);
  const [canScrollLeft, setCanScrollLeft] = useState(false);
  const [canScrollRight, setCanScrollRight] = useState(false);

  const updateScrollButtons = useCallback(() => {
    const el = scrollRef.current;
    if (!el) return;
    const { scrollLeft, scrollWidth, clientWidth } = el;
    setCanScrollLeft(scrollLeft > 4);
    setCanScrollRight(scrollLeft + clientWidth < scrollWidth - 4);
  }, []);

  useEffect(() => {
    updateScrollButtons();
    window.addEventListener('resize', updateScrollButtons);
    return () => window.removeEventListener('resize', updateScrollButtons);
  }, [updateScrollButtons]);

  const scrollByCards = (direction) => {
    const el = scrollRef.current;
    if (!el) return;
    const distance = Math.max(280, Math.floor(el.clientWidth * 0.75));
    el.scrollBy({
      left: direction === 'right' ? distance : -distance,
      behavior: 'smooth',
    });
  };

  const handleToggleContainer = (filterKey) => {
    if (typeof onSelectFilter !== 'function') return;
    onSelectFilter(activeFilter === filterKey ? null : filterKey);
  };

  const existingCards = [
    {
      key: 'existing-new',
      title: 'New / Awaiting OTP',
      value: existingCounts.newCount,
      description: 'Stock reserved, awaiting confirmation',
      icon: Clock,
      highlight: false,
      interactive: false,
    },
    {
      key: 'existing-fulfilment',
      title: 'In Fulfilment & Transit',
      value: existingCounts.inFulfilmentCount,
      description: 'Confirmed → Shipped → Delivered',
      icon: Truck,
      highlight: true,
      interactive: false,
    },
    {
      key: 'existing-completed',
      title: 'Completed Orders',
      value: existingCounts.completedCount,
      description: 'Successfully delivered & closed',
      icon: CheckCircle2,
      highlight: false,
      interactive: false,
    },
    {
      key: 'existing-cancelled',
      title: 'Cancelled Orders',
      value: existingCounts.cancelledCount,
      description: 'Stock automatically restored',
      icon: XCircle,
      highlight: false,
      interactive: false,
    },
  ];

  const managementCards = [
    {
      key: 'new_orders',
      title: 'New Orders',
      value: managementCounts.newOrders,
      description: 'Pending vendor action (New / Confirmed)',
      icon: Inbox,
      accent: 'amber',
      badgeLabel: 'Click to filter',
    },
    {
      key: 'accepted_orders',
      title: 'Accepted Orders',
      value: managementCounts.acceptedOrders,
      description: 'Accepted into fulfilment & completed',
      icon: CheckCheck,
      accent: 'teal',
      badgeLabel: 'Click to filter',
    },
    {
      key: 'rejected_orders',
      title: 'Rejected Orders',
      value: managementCounts.rejectedOrders,
      description: 'Rejected / cancelled orders with reason',
      icon: Ban,
      accent: 'red',
      badgeLabel: 'Click to filter',
    },
  ];

  return (
    <div className="space-y-2.5 overflow-hidden">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-xs text-brand-muted">
          <span className="font-semibold text-brand-text">Order Summary Overview</span>
          {activeFilter && (
            <button
              type="button"
              onClick={() => onSelectFilter(null)}
              className="px-2 py-0.5 rounded-full text-[11px] font-bold bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
            >
              Showing:{' '}
              {activeFilter === 'new_orders'
                ? 'New Orders'
                : activeFilter === 'accepted_orders'
                ? 'Accepted Orders'
                : 'Rejected Orders'}{' '}
              ×
            </button>
          )}
        </div>

        <div className="flex items-center gap-1.5 shrink-0">
          <button
            type="button"
            onClick={() => scrollByCards('left')}
            disabled={!canScrollLeft}
            aria-label="Scroll summary cards left"
            className={`w-8 h-8 rounded-lg border flex items-center justify-center transition-all ${
              canScrollLeft
                ? 'bg-white border-brand-border text-[#0F766E] hover:bg-[#CCFBF1] hover:border-[#14B8A6] cursor-pointer shadow-2xs'
                : 'bg-brand-background border-brand-border/60 text-brand-muted/40 cursor-not-allowed'
            }`}
          >
            <ChevronLeft className="w-4 h-4" />
          </button>
          <button
            type="button"
            onClick={() => scrollByCards('right')}
            disabled={!canScrollRight}
            aria-label="Scroll summary cards right"
            className={`w-8 h-8 rounded-lg border flex items-center justify-center transition-all ${
              canScrollRight
                ? 'bg-white border-brand-border text-[#0F766E] hover:bg-[#CCFBF1] hover:border-[#14B8A6] cursor-pointer shadow-2xs'
                : 'bg-brand-background border-brand-border/60 text-brand-muted/40 cursor-not-allowed'
            }`}
          >
            <ChevronRight className="w-4 h-4" />
          </button>
        </div>
      </div>

      <div
        ref={scrollRef}
        onScroll={updateScrollButtons}
        className="flex gap-4 overflow-x-auto scroll-smooth pb-1 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
      >
        {existingCards.map((card) => (
          <div
            key={card.key}
            className="flex-none w-[260px] sm:w-[270px] lg:w-[calc(25%-12px)] min-w-[235px]"
          >
            <VendorStatCard
              title={card.title}
              value={card.value}
              description={card.description}
              icon={card.icon}
              highlight={card.highlight}
            />
          </div>
        ))}

        {managementCards.map((card) => {
          const Icon = card.icon;
          const isSelected = activeFilter === card.key;
          const iconStyles =
            card.accent === 'red'
              ? 'bg-red-50 text-red-600'
              : card.accent === 'amber'
              ? 'bg-amber-50 text-amber-700'
              : 'bg-[#CCFBF1] text-[#0F766E]';

          return (
            <button
              key={card.key}
              type="button"
              onClick={() => handleToggleContainer(card.key)}
              aria-pressed={isSelected}
              className={`flex-none w-[260px] sm:w-[270px] lg:w-[calc(25%-12px)] min-w-[235px] min-h-[116px] text-left rounded-xl border p-4 transition-all duration-200 cursor-pointer flex flex-col justify-between gap-2 shadow-xs ${
                isSelected
                  ? 'bg-[#CCFBF1]/45 border-[#0F766E] ring-2 ring-[#0F766E]/25 shadow-sm'
                  : 'bg-white border-[#E2E8F0] hover:border-[#14B8A6] hover:shadow-md'
              }`}
            >
              <div className="flex items-center justify-between gap-2 w-full">
                <span className="text-[11px] font-bold uppercase tracking-wide text-[#64748B] truncate">
                  {card.title}
                </span>
                <div
                  className={`w-9 h-9 rounded-lg flex items-center justify-center shrink-0 ${iconStyles}`}
                >
                  <Icon className="w-4 h-4 stroke-[2]" />
                </div>
              </div>

              <div className="w-full">
                <p className="text-lg xl:text-xl font-bold text-[#172B29] tracking-tight leading-snug tabular-nums">
                  {card.value}
                </p>
              </div>

              <div className="pt-2 border-t border-[#E2E8F0]/70 flex items-center justify-between gap-2 w-full">
                <span className="text-[11px] text-[#64748B] truncate">
                  {card.description}
                </span>
                <span
                  className={`shrink-0 px-2 py-0.5 rounded-full text-[10px] font-bold ${
                    isSelected
                      ? 'bg-[#0F766E] text-white'
                      : 'bg-[#F5FAF8] text-[#0F766E] border border-[#14B8A6]/30'
                  }`}
                >
                  {isSelected ? 'Selected' : 'Filter'}
                </span>
              </div>
            </button>
          );
        })}
      </div>
    </div>
  );
}

export default OrderSummaryCarousel;
