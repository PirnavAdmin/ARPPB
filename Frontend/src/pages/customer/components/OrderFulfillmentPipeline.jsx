import React from 'react';
import { CheckCircle2, Circle, XCircle } from 'lucide-react';

const StageIllustration = ({ step, isCurrent, isCompleted }) => {
  if (!isCurrent) {
    return (
      <div
        className={`w-10 h-10 rounded-full flex items-center justify-center border-2 transition-colors ${
          isCompleted
            ? 'bg-emerald-50 border-[#16A34A] text-[#16A34A]'
            : 'bg-white border-[#CBD5E1] text-[#94A3B8]'
        }`}
      >
        {isCompleted ? (
          <CheckCircle2 className="w-5 h-5" />
        ) : (
          <Circle className="w-4 h-4" />
        )}
      </div>
    );
  }

  switch (step) {
    case 'New':
      return (
        <svg viewBox="0 0 48 48" className="w-11 h-11 overflow-visible">
          <g className="ofp-doc-slide">
            <rect x="11" y="7" width="24" height="32" rx="3" fill="#ffffff" stroke="#0F766E" strokeWidth="2" />
            <line x1="16" y1="15" x2="30" y2="15" stroke="#0F766E" strokeWidth="2" strokeLinecap="round" className="ofp-line-1" />
            <line x1="16" y1="21" x2="28" y2="21" stroke="#14B8A6" strokeWidth="2" strokeLinecap="round" className="ofp-line-2" />
            <line x1="16" y1="27" x2="25" y2="27" stroke="#5EEAD4" strokeWidth="2" strokeLinecap="round" className="ofp-line-3" />
            <circle cx="33" cy="33" r="7" fill="#16A34A" className="ofp-pop" />
            <path d="M30 33 L32.2 35.2 L36.5 30.8" fill="none" stroke="#fff" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
          </g>
        </svg>
      );

    case 'Confirmed':
      return (
        <svg viewBox="0 0 48 48" className="w-11 h-11 overflow-visible">
          <circle cx="24" cy="24" r="18" fill="#CCFBF1" className="ofp-pulse" />
          <circle cx="24" cy="24" r="14" fill="#16A34A" />
          <path
            d="M17 24.5 L21.8 29.2 L31.5 19"
            fill="none"
            stroke="#ffffff"
            strokeWidth="2.8"
            strokeLinecap="round"
            strokeLinejoin="round"
            className="ofp-check-draw"
          />
        </svg>
      );

    case 'Processing':
      return (
        <svg viewBox="0 0 48 48" className="w-11 h-11 overflow-visible">
          <g className="ofp-gear-cw" style={{ transformOrigin: '19px 25px' }}>
            <circle cx="19" cy="25" r="8" fill="#CCFBF1" stroke="#0F766E" strokeWidth="2.2" strokeDasharray="3.5 2.5" />
            <circle cx="19" cy="25" r="3" fill="#0F766E" />
          </g>
          <g className="ofp-gear-ccw" style={{ transformOrigin: '32px 17px' }}>
            <circle cx="32" cy="17" r="6" fill="#D1FAE5" stroke="#16A34A" strokeWidth="2" strokeDasharray="3 2" />
            <circle cx="32" cy="17" r="2.2" fill="#16A34A" />
          </g>
        </svg>
      );

    case 'Packed':
      return (
        <svg viewBox="0 0 48 48" className="w-11 h-11 overflow-visible">
          {/* Small packages dropping into box */}
          <rect x="17" y="9" width="6" height="6" rx="1" fill="#14B8A6" className="ofp-pkg-drop-1" />
          <rect x="25" y="9" width="6" height="6" rx="1" fill="#0F766E" className="ofp-pkg-drop-2" />
          {/* Box body */}
          <rect x="11" y="21" width="26" height="18" rx="2" fill="#FDE68A" stroke="#B45309" strokeWidth="1.8" />
          {/* Box flaps */}
          <path d="M11 21 L18 15 L24 21" fill="#FCD34D" stroke="#B45309" strokeWidth="1.5" className="ofp-flap-left" />
          <path d="M37 21 L30 15 L24 21" fill="#FCD34D" stroke="#B45309" strokeWidth="1.5" className="ofp-flap-right" />
          {/* Packing tape seal */}
          <rect x="22" y="21" width="4" height="8" fill="#0F766E" opacity="0.85" className="ofp-tape-seal" />
          <circle cx="36" cy="36" r="6.5" fill="#16A34A" className="ofp-pop-late" />
          <path d="M33.3 36 L35.2 38 L38.8 34.2" fill="none" stroke="#fff" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" className="ofp-pop-late" />
        </svg>
      );

    case 'Shipped':
      return (
        <svg viewBox="0 0 48 48" className="w-11 h-11 overflow-visible">
          <line x1="3" y1="21" x2="9" y2="21" stroke="#14B8A6" strokeWidth="2" strokeLinecap="round" className="ofp-wind-1" />
          <line x1="5" y1="26" x2="10" y2="26" stroke="#0F766E" strokeWidth="2" strokeLinecap="round" className="ofp-wind-2" />
          <g className="ofp-truck-drive">
            <rect x="11" y="16" width="18" height="14" rx="2" fill="#0F766E" />
            <path d="M29 20 L36 20 L39 25 L39 30 L29 30 Z" fill="#14B8A6" />
            <rect x="31" y="22" width="5" height="3.5" rx="0.5" fill="#CCFBF1" />
            <circle cx="17" cy="32" r="3.5" fill="#0F172A" stroke="#fff" strokeWidth="1.2" />
            <circle cx="34" cy="32" r="3.5" fill="#0F172A" stroke="#fff" strokeWidth="1.2" />
          </g>
        </svg>
      );

    case 'Delivered':
      return (
        <svg viewBox="0 0 48 48" className="w-11 h-11 overflow-visible">
          {/* House */}
          <path d="M27 22 L35 15 L43 22 V36 H27 Z" fill="#ECFDF5" stroke="#0F766E" strokeWidth="1.8" strokeLinejoin="round" />
          <rect x="33" y="27" width="4" height="9" fill="#0F766E" />
          {/* Mini truck */}
          <rect x="6" y="24" width="11" height="9" rx="1.5" fill="#14B8A6" />
          <circle cx="9.5" cy="34.5" r="2" fill="#0F172A" />
          <circle cx="14.5" cy="34.5" r="2" fill="#0F172A" />
          {/* Moving package */}
          <rect x="16" y="25" width="6" height="6" rx="1" fill="#F59E0B" className="ofp-pkg-deliver" />
          {/* Checkmark */}
          <circle cx="39" cy="13" r="5.5" fill="#16A34A" className="ofp-pop-late" />
          <path d="M36.8 13 L38.4 14.6 L41.3 11.5" fill="none" stroke="#fff" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" className="ofp-pop-late" />
        </svg>
      );

    case 'Completed':
    default:
      return (
        <svg viewBox="0 0 48 48" className="w-11 h-11 overflow-visible">
          <circle cx="11" cy="13" r="2" fill="#F59E0B" className="ofp-confetti-1" />
          <circle cx="38" cy="12" r="2" fill="#14B8A6" className="ofp-confetti-2" />
          <circle cx="10" cy="34" r="1.8" fill="#16A34A" className="ofp-confetti-2" />
          <circle cx="39" cy="33" r="2" fill="#F59E0B" className="ofp-confetti-1" />
          <g className="ofp-badge-pop" style={{ transformOrigin: '24px 24px' }}>
            <circle cx="24" cy="24" r="15" fill="#16A34A" />
            <path
              d="M17 24.5 L21.8 29.2 L31.5 19"
              fill="none"
              stroke="#ffffff"
              strokeWidth="2.8"
              strokeLinecap="round"
              strokeLinejoin="round"
              className="ofp-check-draw"
            />
          </g>
        </svg>
      );
  }
};

export default function OrderFulfillmentPipeline({
  steps = [],
  currentIdx = 0,
  orderStatus = 'New',
  timeline = [],
  isCancelled = false,
  terminalLabel = 'Cancelled',
  cancellationReason = '',
}) {
  const progressPct = isCancelled
    ? 0
    : steps.length > 1
    ? Math.max(0, Math.min(100, (currentIdx / (steps.length - 1)) * 100))
    : 0;

  return (
    <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0]">
      <style>{`
        @keyframes ofpDocSlide { 0% { opacity: 0; transform: translateY(6px); } 25%, 100% { opacity: 1; transform: translateY(0); } }
        @keyframes ofpLine { 0%, 15% { stroke-dasharray: 20; stroke-dashoffset: 20; } 45%, 100% { stroke-dasharray: 20; stroke-dashoffset: 0; } }
        @keyframes ofpPulse { 0%, 100% { transform: scale(0.92); opacity: 0.7; } 50% { transform: scale(1.08); opacity: 1; } }
        @keyframes ofpCheckDraw { 0% { stroke-dasharray: 26; stroke-dashoffset: 26; } 40%, 100% { stroke-dasharray: 26; stroke-dashoffset: 0; } }
        @keyframes ofpSpinCW { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
        @keyframes ofpSpinCCW { from { transform: rotate(360deg); } to { transform: rotate(0deg); } }
        @keyframes ofpPkgDrop { 0% { opacity: 0; transform: translateY(-6px); } 30% { opacity: 1; transform: translateY(9px); } 45%, 100% { opacity: 0; transform: translateY(12px); } }
        @keyframes ofpPopLate { 0%, 55% { opacity: 0; transform: scale(0.4); } 75%, 100% { opacity: 1; transform: scale(1); } }
        @keyframes ofpTruckDrive { 0%, 100% { transform: translateX(-2px); } 50% { transform: translateX(3px); } }
        @keyframes ofpWind { 0% { opacity: 0.2; transform: translateX(2px); } 50% { opacity: 0.9; transform: translateX(-2px); } 100% { opacity: 0.2; transform: translateX(2px); } }
        @keyframes ofpPkgDeliver { 0% { transform: translateX(0px); opacity: 1; } 55% { transform: translateX(13px); opacity: 1; } 75%, 100% { transform: translateX(13px); opacity: 0; } }
        @keyframes ofpBadgePop { 0% { transform: scale(0.85); } 40% { transform: scale(1.08); } 65%, 100% { transform: scale(1); } }
        @keyframes ofpConfetti { 0%, 100% { opacity: 0.3; transform: translateY(0px); } 50% { opacity: 1; transform: translateY(-4px); } }

        .ofp-doc-slide { animation: ofpDocSlide 2.6s ease-out infinite; }
        .ofp-line-1 { animation: ofpLine 2.6s ease-out infinite; }
        .ofp-line-2 { animation: ofpLine 2.6s ease-out 0.15s infinite; }
        .ofp-line-3 { animation: ofpLine 2.6s ease-out 0.3s infinite; }
        .ofp-pulse { transform-origin: 24px 24px; animation: ofpPulse 2s ease-in-out infinite; }
        .ofp-check-draw { animation: ofpCheckDraw 2.4s ease-out infinite; }
        .ofp-gear-cw { animation: ofpSpinCW 3.5s linear infinite; }
        .ofp-gear-ccw { animation: ofpSpinCCW 3.5s linear infinite; }
        .ofp-pkg-drop-1 { animation: ofpPkgDrop 2.8s ease-in infinite; }
        .ofp-pkg-drop-2 { animation: ofpPkgDrop 2.8s ease-in 0.25s infinite; }
        .ofp-pop-late { transform-origin: 36px 36px; animation: ofpPopLate 2.8s ease-out infinite; }
        .ofp-truck-drive { animation: ofpTruckDrive 1.8s ease-in-out infinite; }
        .ofp-wind-1 { animation: ofpWind 1.2s ease-in-out infinite; }
        .ofp-wind-2 { animation: ofpWind 1.2s ease-in-out 0.3s infinite; }
        .ofp-pkg-deliver { animation: ofpPkgDeliver 2.6s ease-in-out infinite; }
        .ofp-badge-pop { animation: ofpBadgePop 2.4s ease-out infinite; }
        .ofp-confetti-1 { animation: ofpConfetti 1.8s ease-in-out infinite; }
        .ofp-confetti-2 { animation: ofpConfetti 1.8s ease-in-out 0.4s infinite; }

        @media (prefers-reduced-motion: reduce) {
          .ofp-doc-slide, .ofp-line-1, .ofp-line-2, .ofp-line-3,
          .ofp-pulse, .ofp-check-draw, .ofp-gear-cw, .ofp-gear-ccw,
          .ofp-pkg-drop-1, .ofp-pkg-drop-2, .ofp-pop-late,
          .ofp-truck-drive, .ofp-wind-1, .ofp-wind-2,
          .ofp-pkg-deliver, .ofp-badge-pop, .ofp-confetti-1, .ofp-confetti-2 {
            animation: none !important;
          }
        }
      `}</style>

      <div className="flex items-center justify-between mb-3">
        <span className="text-xs font-bold uppercase tracking-wider text-[#0F172A]">
          Order Fulfilment Pipeline
        </span>
        {isCancelled ? (
          <span className="inline-flex items-center gap-1 text-xs font-bold text-[#DC2626]">
            <XCircle className="w-4 h-4" />
            {terminalLabel}
          </span>
        ) : (
          <span className="text-xs font-semibold text-[#0F766E]">
            Stage {Math.max(1, currentIdx + 1)} of {steps.length}:{' '}
            <strong>{orderStatus}</strong>
          </span>
        )}
      </div>

      {/* Horizontal Connected Progress Line */}
      <div className="overflow-x-auto pb-1">
        <div className="relative min-w-[600px] pt-1">
          {/* Background track */}
          <div className="absolute top-6 left-[7%] right-[7%] h-1 bg-[#E2E8F0] rounded-full z-0" />
          {/* Active progress fill */}
          {!isCancelled && (
            <div
              className="absolute top-6 left-[7%] h-1 bg-[#16A34A] rounded-full z-0 transition-all duration-500"
              style={{ width: `${progressPct * 0.86}%` }}
            />
          )}

          <div className="relative z-10 grid grid-cols-7 gap-2">
            {steps.map((step, idx) => {
              const isCompleted = !isCancelled && idx < currentIdx;
              const isCurrent = !isCancelled && idx === currentIdx;
              const log = timeline.find((t) => t.status === step);

              return (
                <div
                  key={step}
                  className={`flex flex-col items-center text-center p-2 rounded-xl transition-all ${
                    isCurrent
                      ? 'bg-[#CCFBF1]/70 border border-[#0F766E] shadow-xs'
                      : isCompleted
                      ? 'bg-emerald-50/50 border border-emerald-200/70'
                      : 'bg-white/70 border border-transparent'
                  }`}
                >
                  <div className="mb-1.5 flex items-center justify-center">
                    <StageIllustration
                      step={step}
                      isCurrent={isCurrent}
                      isCompleted={isCompleted}
                    />
                  </div>
                  <span
                    className={`text-[11px] font-bold leading-tight ${
                      isCurrent
                        ? 'text-[#0F766E]'
                        : isCompleted
                        ? 'text-emerald-900'
                        : 'text-[#64748B]'
                    }`}
                  >
                    {step}
                  </span>
                  <span className="text-[10px] leading-tight text-[#64748B] truncate max-w-full mt-0.5">
                    {log ? log.timestamp : isCompleted || isCurrent ? (isCurrent ? 'Active' : 'Completed') : 'Pending'}
                  </span>
                </div>
              );
            })}
          </div>
        </div>
      </div>

      {isCancelled && (
        <div className="mt-3 p-2.5 rounded-lg bg-red-50 border border-red-200 text-xs text-[#DC2626] font-medium">
          Order was {terminalLabel.toLowerCase()}
          {cancellationReason ? `: ${cancellationReason}` : '.'}
        </div>
      )}
    </div>
  );
}

