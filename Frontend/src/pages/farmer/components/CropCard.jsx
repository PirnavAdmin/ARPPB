import { formatCurrency } from '../utils/farmerHelpers';
import StatusBadge from './StatusBadge';

function CropCard({ crop, onEdit, onView, onUpdateStock, onDelete }) {
  if (!crop) return null;

  return (
    <div
      className="farmer-card h-full min-w-0 p-4 flex flex-col justify-between relative overflow-hidden"
      style={{ transition: 'transform 0.2s, box-shadow 0.2s' }}
    >
      <div>
        {/* Top Tag & Status */}
        <div className="flex justify-between items-start gap-2 mb-3">
          <span
            className="text-[11px] font-bold uppercase px-2 py-0.5 rounded-md truncate"
            style={{
              color: 'var(--farmer-primary)',
              background: 'var(--farmer-light)',
            }}
          >
            {crop.category} • {crop.season}
          </span>
          <div className="shrink-0">
            <StatusBadge status={crop.status} />
          </div>
        </div>

        {/* Main Info */}
        <div className="mb-3.5 min-w-0">
          <h3 className="m-0 mb-1 text-lg font-bold text-[#0F172A] break-words">
            {crop.name}
          </h3>
          <div className="text-xs text-[#64748B] font-medium">
            Variety: <strong className="text-[#0F172A]">{crop.variety}</strong>
          </div>
          <div className="text-xs text-[#64748B] mt-1 break-words">
            📍 {crop.storageLocation || [crop.village, crop.district].filter(Boolean).join(', ') || 'Farm Warehouse'} ({crop.cultivationArea || crop.cultivationAreaAcres || 0} Acres)
          </div>
        </div>

        {/* Stock & Price Metric Box */}
        <div
          className="grid grid-cols-2 gap-2.5 p-3 rounded-xl border mb-4"
          style={{
            background: '#F8FAF8',
            borderColor: 'var(--farmer-border)',
          }}
        >
          <div className="min-w-0">
            <span className="text-[11px] text-[#64748B] block">
              AVAILABLE STOCK
            </span>
            <strong className="text-base font-bold block truncate" style={{ color: 'var(--farmer-primary)' }}>
              {crop.availableQuantity} {crop.unit}
            </strong>
            <small className="block text-[11px] text-[#64748B] truncate">
              Sold: {crop.soldQuantity || 0} {crop.unit}
            </small>
          </div>

          <div className="min-w-0">
            <span className="text-[11px] text-[#64748B] block">
              EXPECTED PRICE
            </span>
            <strong className="text-base font-bold text-[#0F172A] block truncate">
              {formatCurrency(crop.expectedSellingPrice)}
            </strong>
            <small className="block text-[11px] text-[#64748B] truncate">
              Grade: <strong>{crop.qualityGrade}</strong>
            </small>
          </div>
        </div>
      </div>

      {/* Action Buttons */}
      <div className="flex items-center gap-1.5 flex-wrap mt-auto">
        <button
          type="button"
          className="farmer-btn farmer-btn-outline farmer-btn-sm flex-1 min-w-[84px] whitespace-nowrap !px-2.5"
          onClick={() => onView(crop)}
        >
          View Details
        </button>

        <button
          type="button"
          className="farmer-btn farmer-btn-secondary farmer-btn-sm shrink-0 whitespace-nowrap !px-2.5"
          onClick={() => onUpdateStock(crop)}
          title="Add Harvest Yield"
        >
          + Stock
        </button>

        <button
          type="button"
          className="farmer-btn farmer-btn-outline farmer-btn-sm shrink-0 !px-2.5"
          onClick={() => onEdit(crop)}
          title="Edit Crop"
        >
          ✏️
        </button>

        <button
          type="button"
          className="farmer-btn farmer-btn-danger farmer-btn-sm shrink-0"
          onClick={() => onDelete(crop.id)}
          title="Delete Crop"
        >
          🗑️
        </button>
      </div>
    </div>
  );
}

export default CropCard;
