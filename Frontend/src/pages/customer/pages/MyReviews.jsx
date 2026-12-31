import React, { useEffect, useState, useCallback } from 'react';
import { Star, Trash2, Edit3, CheckCircle2 } from 'lucide-react';
import { toast } from 'sonner';
import { StarRating } from '../../../components/reviews/StarRating';
import { RateReviewDrawer } from '../../../components/reviews/RateReviewDrawer';
import { customerReviewApi } from '../../../services/customerReviewApi';

export default function MyReviews() {
  const [reviews, setReviews] = useState([]);
  const [loading, setLoading] = useState(true);
  const [editing, setEditing] = useState(null);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const res = await customerReviewApi.getMyReviews();
      setReviews(Array.isArray(res?.data) ? res.data : []);
    } catch {
      setReviews([]);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { load(); }, [load]);

  const handleDelete = async (id) => {
    try {
      await customerReviewApi.deleteReview(id);
      toast.success('Review deleted.');
      load();
    } catch (err) {
      toast.error(err?.response?.data?.message || 'Failed to delete review.');
    }
  };

  const avg = reviews.length
    ? (reviews.reduce((s, r) => s + Number(r.overallRating || 0), 0) / reviews.length).toFixed(1)
    : '0.0';

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h1 className="text-xl font-extrabold text-[#17251C]">My Reviews</h1>
          <p className="text-xs text-[#64748B]">Manage your submitted product and seller ratings.</p>
        </div>
        <div className="flex items-center gap-3 bg-white border border-[#E5E7EB] rounded-2xl px-4 py-2 text-xs">
          <span>Total: <strong>{reviews.length}</strong></span>
          <span className="inline-flex items-center gap-1">
            <Star className="w-3.5 h-3.5 fill-[#FFAD00] text-[#FFAD00]" />
            <strong>{avg}</strong>
          </span>
        </div>
      </div>

      {loading ? (
        <div className="space-y-3" aria-busy="true">
          {[1, 2, 3].map((i) => (
            <div key={i} className="arppb-skeleton h-24 rounded-2xl" />
          ))}
        </div>
      ) : reviews.length === 0 ? (
        <div className="bg-white border border-[#E5E7EB] rounded-2xl p-8 text-center text-sm text-[#64748B]">
          No reviews yet. Visit <strong>My Orders</strong> and rate a delivered order to share your experience.
        </div>
      ) : (
        <div className="space-y-3">
          {reviews.map((r) => (
            <div key={r.id} className="bg-white border border-[#E5E7EB] rounded-2xl p-4 space-y-2">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="flex items-center gap-2">
                  <StarRating value={r.overallRating} readOnly size={16} />
                  <span className="text-xs font-bold text-[#00552D] inline-flex items-center gap-1">
                    <CheckCircle2 className="w-3.5 h-3.5" /> Verified Purchase
                  </span>
                </div>
                <span className="text-[11px] text-[#64748B]">
                  Order {r.orderId} · {r.sellerType}
                </span>
              </div>
              {r.reviewText && <p className="text-sm text-[#17251C]">{r.reviewText}</p>}
              <div className="flex items-center gap-2 pt-1">
                <button
                  type="button"
                  onClick={() => setEditing({ ...r, productName: `Order ${r.orderId}` })}
                  className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg border border-[#00552D] text-[#00552D] text-xs font-bold cursor-pointer"
                >
                  <Edit3 className="w-3 h-3" /> Edit
                </button>
                <button
                  type="button"
                  onClick={() => handleDelete(r.id)}
                  className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg border border-red-200 text-red-600 text-xs font-bold cursor-pointer"
                >
                  <Trash2 className="w-3 h-3" /> Delete
                </button>
              </div>
            </div>
          ))}
        </div>
      )}

      <RateReviewDrawer
        open={Boolean(editing)}
        orderItem={editing}
        existingReview={editing}
        onClose={() => setEditing(null)}
        onSubmitted={load}
      />
    </div>
  );
}
