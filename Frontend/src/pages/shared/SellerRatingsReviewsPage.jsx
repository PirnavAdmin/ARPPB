import React, { useEffect, useState, useCallback } from 'react';
import { Star, MessageSquare, Trash2, Edit3, CheckCircle2 } from 'lucide-react';
import { toast } from 'sonner';
import api from '../../API/Config';
import { StarRating } from '../../components/reviews/StarRating';

export default function SellerRatingsReviewsPage() {
  const [summary, setSummary] = useState({ totalReviews: 0, averageRating: 0, star5: 0, star4: 0, star3: 0, star2: 0, star1: 0 });
  const [reviews, setReviews] = useState([]);
  const [ratingFilter, setRatingFilter] = useState('');
  const [loading, setLoading] = useState(true);
  const [replyingId, setReplyingId] = useState(null);
  const [replyDraft, setReplyDraft] = useState('');

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const [sumRes, listRes] = await Promise.all([
        api.get('/api/v1/seller/reviews/summary').then((r) => r.data?.data),
        api.get('/api/v1/seller/reviews', { params: { rating: ratingFilter || undefined } }).then((r) => r.data?.data),
      ]);
      if (sumRes) setSummary(sumRes);
      setReviews(Array.isArray(listRes) ? listRes : []);
    } catch {
      setReviews([]);
    } finally {
      setLoading(false);
    }
  }, [ratingFilter]);

  useEffect(() => { load(); }, [load]);

  const handleSaveReply = async (reviewId) => {
    if (!replyDraft.trim()) return;
    try {
      await api.post(`/api/v1/seller/reviews/${reviewId}/reply`, { replyText: replyDraft.trim() });
      toast.success('Reply saved.');
      setReplyingId(null);
      setReplyDraft('');
      load();
    } catch (err) {
      toast.error(err?.response?.data?.message || 'Failed to save reply.');
    }
  };

  const handleDeleteReply = async (reviewId) => {
    try {
      await api.delete(`/api/v1/seller/reviews/${reviewId}/reply`);
      toast.success('Reply deleted.');
      load();
    } catch (err) {
      toast.error(err?.response?.data?.message || 'Failed to delete reply.');
    }
  };

  const total = Number(summary.totalReviews || 0);
  const avg = Number(summary.averageRating || 0);

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h1 className="text-xl font-extrabold text-[#17251C]">Ratings &amp; Reviews</h1>
          <p className="text-xs text-[#64748B]">Customer feedback and ratings for your store</p>
        </div>
        <div className="flex items-center gap-2 bg-white border border-[#E5E7EB] rounded-2xl px-4 py-2 text-xs">
          <Star className="w-4 h-4 fill-[#FFAD00] text-[#FFAD00]" />
          <strong className="text-base text-[#103D24]">{avg.toFixed(1)}</strong>
          <span className="text-[#64748B]">({total} reviews)</span>
        </div>
      </div>

      <div className="bg-white border border-[#E5E7EB] rounded-2xl p-4 space-y-1.5 text-xs">
        {[5, 4, 3, 2, 1].map((s) => {
          const cnt = Number(summary[`star${s}`] || 0);
          const pct = total > 0 ? Math.round((cnt / total) * 100) : 0;
          return (
            <div key={s} className="flex items-center gap-2">
              <span className="w-10 font-semibold">{s} ★</span>
              <div className="flex-1 h-2 bg-[#E5E7EB] rounded-full overflow-hidden">
                <div className="h-full bg-[#FFAD00] rounded-full transition-all duration-300" style={{ width: `${pct}%` }} />
              </div>
              <span className="w-8 text-right text-[#64748B]">{pct}%</span>
            </div>
          );
        })}
      </div>

      <div className="flex flex-wrap gap-1.5 text-xs">
        {['', '5', '4', '3', '2', '1'].map((val) => (
          <button
            key={val || 'all'}
            type="button"
            onClick={() => setRatingFilter(val)}
            className={`px-3 py-1 rounded-full border font-semibold cursor-pointer ${
              ratingFilter === val ? 'bg-[#103D24] text-white border-[#103D24]' : 'bg-white text-[#17251C] border-[#E5E7EB]'
            }`}
          >
            {val ? `${val} ★` : 'All'}
          </button>
        ))}
      </div>

      {loading ? (
        <div className="space-y-3" aria-busy="true">
          {[1, 2, 3].map((i) => <div key={i} className="arppb-skeleton h-24 rounded-2xl" />)}
        </div>
      ) : reviews.length === 0 ? (
        <div className="bg-white border border-[#E5E7EB] rounded-2xl p-8 text-center text-sm text-[#64748B]">
          No customer reviews yet.
        </div>
      ) : (
        <div className="space-y-3">
          {reviews.map((r) => (
            <div key={r.id} className="bg-white border border-[#E5E7EB] rounded-2xl p-4 space-y-2">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="flex items-center gap-2">
                  <span className="font-bold text-xs text-[#17251C]">{r.customerName}</span>
                  <span className="inline-flex items-center gap-0.5 text-[11px] font-semibold text-[#00552D]">
                    <CheckCircle2 className="w-3 h-3" /> Verified Purchase
                  </span>
                </div>
                <StarRating value={r.overallRating} readOnly size={15} />
              </div>
              {r.reviewText && <p className="text-sm text-[#17251C]">{r.reviewText}</p>}
              {r.replyText && replyingId !== r.id && (
                <div className="bg-[#E8F5E9] border border-[#00552D]/20 rounded-xl p-3 text-xs space-y-1">
                  <div className="font-bold text-[#103D24]">Your Reply</div>
                  <p className="text-[#17251C]">{r.replyText}</p>
                </div>
              )}
              {replyingId === r.id ? (
                <div className="space-y-2 pt-1">
                  <textarea
                    rows={2}
                    value={replyDraft}
                    onChange={(e) => setReplyDraft(e.target.value)}
                    placeholder="Write your reply..."
                    className="w-full rounded-xl border border-[#E5E7EB] p-2.5 text-xs"
                  />
                  <div className="flex gap-2">
                    <button type="button" onClick={() => handleSaveReply(r.id)} className="px-3 py-1.5 rounded-lg bg-[#103D24] text-white text-xs font-bold cursor-pointer">Save Reply</button>
                    <button type="button" onClick={() => { setReplyingId(null); setReplyDraft(''); }} className="px-3 py-1.5 rounded-lg border border-[#E5E7EB] text-xs font-bold cursor-pointer">Cancel</button>
                  </div>
                </div>
              ) : (
                <div className="flex items-center gap-2 pt-1">
                  <button
                    type="button"
                    onClick={() => { setReplyingId(r.id); setReplyDraft(r.replyText || ''); }}
                    className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg border border-[#00552D] text-[#00552D] text-xs font-bold cursor-pointer"
                  >
                    {r.replyText ? <Edit3 className="w-3 h-3" /> : <MessageSquare className="w-3 h-3" />}
                    {r.replyText ? 'Edit Reply' : 'Reply'}
                  </button>
                  {r.replyText && (
                    <button
                      type="button"
                      onClick={() => handleDeleteReply(r.id)}
                      className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg border border-red-200 text-red-600 text-xs font-bold cursor-pointer"
                    >
                      <Trash2 className="w-3 h-3" /> Delete Reply
                    </button>
                  )}
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
