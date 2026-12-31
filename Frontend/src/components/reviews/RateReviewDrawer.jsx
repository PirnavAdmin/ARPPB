import React, { useEffect, useState } from 'react';
import { X, Loader2 } from 'lucide-react';
import { toast } from 'sonner';
import { StarRating } from './StarRating';
import { customerReviewApi } from '../../services/customerReviewApi';

export function RateReviewDrawer({ open, orderItem, existingReview = null, onClose, onSubmitted }) {
  const [overallRating, setOverallRating] = useState(0);
  const [freshnessRating, setFreshnessRating] = useState(0);
  const [packagingRating, setPackagingRating] = useState(0);
  const [deliveryRating, setDeliveryRating] = useState(0);
  const [sellerRating, setSellerRating] = useState(0);
  const [reviewText, setReviewText] = useState('');
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    if (!open) return;
    setOverallRating(existingReview?.overallRating || 0);
    setFreshnessRating(existingReview?.freshnessRating || 0);
    setPackagingRating(existingReview?.packagingRating || 0);
    setDeliveryRating(existingReview?.deliveryRating || 0);
    setSellerRating(existingReview?.sellerRating || 0);
    setReviewText(existingReview?.reviewText || '');
  }, [open, existingReview]);

  useEffect(() => {
    if (!open) return undefined;
    const onKey = (e) => {
      if (e.key === 'Escape') onClose?.();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open, onClose]);

  if (!open || !orderItem) return null;

  const handleSubmit = async (e) => {
    e.preventDefault();
    if (overallRating < 1) {
      toast.error('Please select an overall rating.');
      return;
    }
    setSubmitting(true);
    try {
      const payload = {
        orderSource: orderItem.sellerType || 'Vendor',
        orderId: String(orderItem.orderId || orderItem.id || ''),
        orderItemId: String(orderItem.orderItemId || orderItem.id || ''),
        productId: orderItem.productId || null,
        sellerId: orderItem.sellerId || null,
        sellerType: orderItem.sellerType || 'Vendor',
        overallRating,
        freshnessRating: freshnessRating || null,
        packagingRating: packagingRating || null,
        deliveryRating: deliveryRating || null,
        sellerRating: sellerRating || null,
        reviewText: reviewText.trim() || null,
      };
      if (existingReview?.id) {
        await customerReviewApi.updateReview(existingReview.id, payload);
      } else {
        await customerReviewApi.createReview(payload);
      }
      toast.success('Thank you! Your review has been submitted successfully.');
      onSubmitted?.();
      onClose?.();
    } catch (err) {
      toast.error(err?.response?.data?.message || err?.message || 'Unable to submit review.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 flex justify-end bg-black/40" role="dialog" aria-modal="true" aria-label="Rate & Review">
      <div className="w-full max-w-[500px] h-full bg-white sm:rounded-l-2xl shadow-2xl flex flex-col overflow-hidden">
        <div className="px-5 py-4 border-b border-[#E5E7EB] flex items-center justify-between bg-[#103D24] text-white">
          <h2 className="text-base font-bold">{existingReview ? 'Edit Review' : 'Rate & Review'}</h2>
          <button type="button" onClick={onClose} aria-label="Close drawer" className="p-1 rounded-lg hover:bg-white/10 cursor-pointer">
            <X className="w-5 h-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="flex-1 flex flex-col min-h-0">
          <div className="flex-1 overflow-y-auto p-5 space-y-5 bg-[#FAFAF7]">
            <div className="bg-white border border-[#E5E7EB] rounded-2xl p-3.5 flex items-center gap-3">
              {orderItem.imageUrl && (
                <img src={orderItem.imageUrl} alt={orderItem.productName} className="w-14 h-14 rounded-xl object-cover border border-[#E5E7EB]" />
              )}
              <div className="min-w-0">
                <div className="font-bold text-sm text-[#17251C] truncate">{orderItem.productName || orderItem.product}</div>
                <div className="text-xs text-[#64748B]">
                  {orderItem.sellerName || 'Verified Seller'} · {orderItem.orderCode || orderItem.orderId}
                </div>
              </div>
            </div>

            <div className="bg-white border border-[#E5E7EB] rounded-2xl p-4 space-y-2">
              <div className="text-xs font-bold text-[#17251C]">Overall Rating *</div>
              <StarRating value={overallRating} onChange={setOverallRating} size={30} showLabel ariaLabel="Overall Rating" />
            </div>

            <div className="bg-white border border-[#E5E7EB] rounded-2xl p-4 space-y-3">
              <div className="text-xs font-bold text-[#17251C]">Detailed Ratings (Optional)</div>
              {[
                ['Freshness', freshnessRating, setFreshnessRating],
                ['Packaging', packagingRating, setPackagingRating],
                ['Delivery', deliveryRating, setDeliveryRating],
                ['Seller Experience', sellerRating, setSellerRating],
              ].map(([label, val, setter]) => (
                <div key={label} className="flex items-center justify-between gap-2 text-xs text-[#17251C]">
                  <span>{label}</span>
                  <StarRating value={val} onChange={setter} size={18} ariaLabel={label} />
                </div>
              ))}
            </div>

            <div className="bg-white border border-[#E5E7EB] rounded-2xl p-4 space-y-2">
              <div className="flex items-center justify-between">
                <label htmlFor="arppb-review-text" className="text-xs font-bold text-[#17251C]">Your Review</label>
                <span className="text-[11px] text-[#64748B]">{reviewText.length}/1000</span>
              </div>
              <textarea
                id="arppb-review-text"
                rows={4}
                maxLength={1000}
                value={reviewText}
                onChange={(e) => setReviewText(e.target.value)}
                placeholder="Share your experience with this product..."
                className="w-full rounded-xl border border-[#E5E7EB] p-3 text-sm focus:outline-none focus:ring-2 focus:ring-[#00552D]/30"
              />
            </div>
          </div>

          <div className="p-4 border-t border-[#E5E7EB] bg-white">
            <button
              type="submit"
              disabled={submitting || overallRating < 1}
              className="w-full h-11 rounded-xl bg-[#103D24] hover:bg-[#00552D] text-white text-sm font-bold inline-flex items-center justify-center gap-2 disabled:opacity-50 cursor-pointer"
            >
              {submitting && <Loader2 className="w-4 h-4 animate-spin" />}
              <span>{existingReview ? 'Update Review' : 'Submit Review'}</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}

export default RateReviewDrawer;
