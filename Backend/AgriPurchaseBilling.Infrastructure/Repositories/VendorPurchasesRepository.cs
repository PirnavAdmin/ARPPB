using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs.VendorPortal;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using AgriPurchaseBilling.Infrastructure.Data;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public sealed class VendorPurchasesRepository : IVendorPurchasesRepository
    {
        private readonly VendorPortalDb _db;
        private readonly AppDbContext? _appDb;

        public VendorPurchasesRepository(VendorPortalDb db, AppDbContext? appDb = null)
        {
            _db = db;
            _appDb = appDb;
        }

        public async Task<VendorPurchasesSummaryDto> GetSummaryAsync(long vendorId, CancellationToken ct)
        {
            return await _db.ProcAsync(
                "sp_Vendor_GetPurchasesSummary",
                new (string, object?)[]
                {
                    ("p_vendor_id", vendorId),
                    ("p_from_date", null),
                    ("p_to_date", null)
                },
                async r =>
                {
                    var items = await RowMapper.ReadListAsync<VendorPurchasesSummaryDto>(r);
                    var summary = items.FirstOrDefault() ?? new VendorPurchasesSummaryDto();
                    summary.TotalPurchases = summary.FarmerPurchaseCount + summary.MiddlemanPurchaseCount;
                    return summary;
                },
                ct);
        }

        public async Task<PagedResult<VendorPurchaseItemDto>> GetPurchasesAsync(long vendorId, PurchasesQuery q, CancellationToken ct)
        {
            var page = Args.Page(q.Page);
            var size = Args.Size(q.PageSize);

            return await _db.ProcAsync(
                "sp_Vendor_GetPurchases",
                new (string, object?)[]
                {
                    ("p_vendor_id", vendorId),
                    ("p_supplier_category", Args.Clean(q.SupplierCategory)),
                    ("p_payment_status", Args.Clean(q.PaymentStatus)),
                    ("p_crop", Args.Clean(q.Crop)),
                    ("p_search", Args.Clean(q.Search)),
                    ("p_from_date", Args.Day(q.FromDate)),
                    ("p_to_date", Args.NextDay(q.ToDate)),
                    ("p_page_number", page),
                    ("p_page_size", size)
                },
                async r =>
                {
                    long total = 0;
                    if (await r.ReadAsync(ct))
                    {
                        total = Convert.ToInt64(r[0]);
                    }

                    var items = new List<VendorPurchaseItemDto>();
                    if (await r.NextResultAsync(ct))
                    {
                        items = await RowMapper.ReadListAsync<VendorPurchaseItemDto>(r);
                    }

                    return new PagedResult<VendorPurchaseItemDto>
                    {
                        Total = total,
                        Page = page,
                        PageSize = size,
                        Items = items
                    };
                },
                ct);
        }

        public async Task<VendorPurchaseItemDto?> GetPurchaseByIdAsync(long vendorId, string id, string supplierCategory, CancellationToken ct)
        {
            return await _db.ProcAsync(
                "sp_Vendor_GetPurchaseById",
                new (string, object?)[]
                {
                    ("p_vendor_id", vendorId),
                    ("p_purchase_id", id),
                    ("p_supplier_category", Args.Clean(supplierCategory) ?? "Farmer")
                },
                async r =>
                {
                    var items = await RowMapper.ReadListAsync<VendorPurchaseItemDto>(r);
                    return items.FirstOrDefault();
                },
                ct);
        }

        public async Task<VendorPurchaseItemDto> CreatePurchaseAsync(long vendorId, CreateVendorPurchaseRequest request, CancellationToken ct)
        {
            var isMiddleman = string.Equals(request.SupplierCategory, "Middleman", StringComparison.OrdinalIgnoreCase);
            var proc = isMiddleman ? "sp_Vendor_CreateMiddlemanPurchase" : "sp_Vendor_CreateFarmerPurchase";
            var idParam = isMiddleman ? "p_middleman_id" : "p_farmer_id";
            var prefix = isMiddleman ? "PUR-M-" : "PUR-F-";

            var purchaseCode = string.IsNullOrWhiteSpace(request.PurchaseCode)
                ? $"{prefix}{DateTime.UtcNow:yyyyMMddHHmmss}-{Random.Shared.Next(100, 999)}"
                : request.PurchaseCode.Trim();

            var billNumber = string.IsNullOrWhiteSpace(request.BillNumber)
                ? $"BILL-{DateTime.UtcNow:yyyyMMdd}-{Random.Shared.Next(1000, 9999)}"
                : request.BillNumber.Trim();

            var productSubtotal = Math.Round(request.Quantity * request.RatePerUnit, 2);

            var total = isMiddleman
                ? (request.TotalAmount > 0 ? request.TotalAmount : productSubtotal)
                : productSubtotal;
            decimal due;
            if (request.DueAmount.HasValue)
            {
                due = Math.Clamp(request.DueAmount.Value, 0m, total);
            }
            else if (string.Equals(request.PaymentStatus, "Paid", StringComparison.OrdinalIgnoreCase))
            {
                due = 0m;
            }
            else
            {
                due = total;
            }

            var spArgs = new List<(string, object?)>
            {
                ("p_vendor_id", vendorId),
                (idParam, request.SupplierId),
                ("p_purchase_code", purchaseCode),
                ("p_bill_number", billNumber),
                ("p_crop_name", request.CropName.Trim()),
                ("p_crop_variety", string.IsNullOrWhiteSpace(request.CropVariety) ? "Standard" : request.CropVariety.Trim()),
                ("p_quantity", request.Quantity),
                ("p_unit", string.IsNullOrWhiteSpace(request.Unit) ? "Quintal" : request.Unit.Trim()),
                ("p_rate_per_unit", request.RatePerUnit),
                ("p_total_amount", total),
                ("p_due_amount", due),
                ("p_payment_status", string.IsNullOrWhiteSpace(request.PaymentStatus) ? "Pending" : request.PaymentStatus.Trim()),
                ("p_purchase_date", request.PurchaseDate ?? DateTime.UtcNow)
            };

            if (!isMiddleman)
            {
                spArgs.Add(("p_additional_charges", 0m));
                spArgs.Add(("p_charges_json", null));
                spArgs.Add(("p_payment_mode", string.IsNullOrWhiteSpace(request.FarmerPaymentMode) ? "Bank Transfer" : request.FarmerPaymentMode.Trim()));
            }

            return await _db.ProcAsync(
                proc,
                spArgs.ToArray(),
                async r =>
                {
                    var items = await RowMapper.ReadListAsync<VendorPurchaseItemDto>(r);
                    var item = items.FirstOrDefault();
                    if (item == null)
                        throw new VendorPortalException(500, "Failed to create purchase record.");
                    if (_appDb != null &&
                        string.Equals(item.SupplierCategory, "Farmer", StringComparison.OrdinalIgnoreCase) &&
                        request.SupplierId > 0)
                    {
                        try
                        {
                            _appDb.FarmerNotifications.Add(new AgriPurchaseBilling.Domain.Entities.FarmerNotification
                            {
                                NotificationCode = $"NTF-{Guid.NewGuid().ToString("N")[..8].ToUpperInvariant()}",
                                FarmerId = request.SupplierId,
                                Title = "New Vendor Order Received",
                                Detail = $"Vendor order {item.Id} for {request.CropName} ({request.Quantity} {request.Unit}) received.",
                                Category = "orders",
                                Type = "info",
                                TargetPage = "orders",
                                TargetId = item.Id.ToString(),
                                IsRead = false,
                                CreatedAt = DateTime.UtcNow
                            });
                            await _appDb.SaveChangesAsync(ct);
                        }
                        catch
                        {
                            // Non-blocking notification
                        }
                    }
                    return item;
                },
                ct);
        }

        public async Task<VendorPurchaseItemDto> UpdatePurchaseStatusAsync(
            long vendorId, string id, string supplierCategory, UpdateVendorPurchaseStatusRequest request, CancellationToken ct)
        {
            return await _db.ProcAsync(
                "sp_Vendor_UpdatePurchaseStatus",
                new (string, object?)[]
                {
                    ("p_vendor_id", vendorId),
                    ("p_purchase_id", id),
                    ("p_supplier_category", Args.Clean(supplierCategory) ?? "Farmer"),
                    ("p_payment_status", Args.Clean(request.PaymentStatus)),
                    ("p_due_amount", request.DueAmount)
                },
                async r =>
                {
                    var items = await RowMapper.ReadListAsync<VendorPurchaseItemDto>(r);
                    var item = items.FirstOrDefault();
                    if (item == null)
                        throw new VendorPortalException(404, "Purchase not found.");
                    return item;
                },
                ct);
        }

        public async Task<byte[]> ExportPurchasesCsvAsync(long vendorId, PurchasesQuery query, CancellationToken ct)
        {
            query.Page = 1;
            query.PageSize = 5000;
            var result = await GetPurchasesAsync(vendorId, query, ct);

            var sb = new StringBuilder();
            sb.AppendLine("Purchase Code,Supplier Category,Supplier Name,Mobile,Bill Number,Crop Name,Variety,Quantity,Unit,Rate Per Unit,Total Amount,Due Amount,Paid Amount,Payment Status,Purchase Date");

            foreach (var p in result.Items)
            {
                sb.AppendLine($"\"{p.PurchaseCode}\",\"{p.SupplierCategory}\",\"{p.SupplierName}\",\"{p.MobileNumber}\",\"{p.BillNumber}\",\"{p.CropName}\",\"{p.CropVariety}\",{p.Quantity},\"{p.Unit}\",{p.RatePerUnit},{p.TotalAmount},{p.DueAmount},{p.PaidAmount},\"{p.PaymentStatus}\",\"{p.PurchaseDate:yyyy-MM-dd}\"");
            }

            return Encoding.UTF8.GetBytes(sb.ToString());
        }

        public async Task<PurchaseTransportTrackingResponseDto?> GetFarmerPurchaseTransportTrackingAsync(
            long purchaseId, string? purchaseCode, CancellationToken ct)
        {
            var dispatchResult = await _db.ProcAsync(
                "sp_vp_purchase_farmer_transport_get",
                new (string, object?)[]
                {
                    ("p_purchase_code", purchaseCode ?? string.Empty),
                    ("p_purchase_id", purchaseId)
                },
                async r =>
                {
                    if (!await r.ReadAsync(ct)) return null;
                    var sessionId = r.IsDBNull(r.GetOrdinal("tracking_session_id")) ? null : r.GetString(r.GetOrdinal("tracking_session_id"));
                    var fmOrderId = r.GetInt64(r.GetOrdinal("order_id"));
                    var transport = new PurchaseTransportDto
                    {
                        Id = r.GetInt64(r.GetOrdinal("id")),
                        PurchaseId = purchaseId,
                        PurchaseCode = r.IsDBNull(r.GetOrdinal("order_code")) ? purchaseCode : r.GetString(r.GetOrdinal("order_code")),
                        TransporterName = r.GetString(r.GetOrdinal("transporter_name")),
                        VehicleNumber = r.GetString(r.GetOrdinal("vehicle_number")),
                        DriverName = r.GetString(r.GetOrdinal("driver_name")),
                        DriverContact = r.GetString(r.GetOrdinal("driver_contact")),
                        LrNumber = r.GetString(r.GetOrdinal("lr_number")),
                        DispatchDate = r.GetDateTime(r.GetOrdinal("dispatch_date")).ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture),
                        ExpectedDeliveryDate = r.GetDateTime(r.GetOrdinal("expected_delivery_date")).ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture),
                        TransportCharges = r.GetDecimal(r.GetOrdinal("transport_charges")),
                        Notes = r.IsDBNull(r.GetOrdinal("notes")) ? null : r.GetString(r.GetOrdinal("notes")),
                        ShipmentStatus = r.GetString(r.GetOrdinal("shipment_status")),
                        DispatchedAt = r.IsDBNull(r.GetOrdinal("dispatched_at")) ? null : r.GetDateTime(r.GetOrdinal("dispatched_at")),
                        DeliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? null : r.GetDateTime(r.GetOrdinal("delivered_at")),
                        TrackingStatus = r.GetString(r.GetOrdinal("tracking_status")),
                        TrackingSessionId = sessionId,
                        TrackingStartedAt = r.IsDBNull(r.GetOrdinal("tracking_started_at")) ? null : r.GetDateTime(r.GetOrdinal("tracking_started_at")),
                        TrackingPausedAt = r.IsDBNull(r.GetOrdinal("tracking_paused_at")) ? null : r.GetDateTime(r.GetOrdinal("tracking_paused_at")),
                        TrackingStoppedAt = r.IsDBNull(r.GetOrdinal("tracking_stopped_at")) ? null : r.GetDateTime(r.GetOrdinal("tracking_stopped_at")),
                        LastLatitude = r.IsDBNull(r.GetOrdinal("last_latitude")) ? null : r.GetDecimal(r.GetOrdinal("last_latitude")),
                        LastLongitude = r.IsDBNull(r.GetOrdinal("last_longitude")) ? null : r.GetDecimal(r.GetOrdinal("last_longitude")),
                        LastLocationAt = r.IsDBNull(r.GetOrdinal("last_location_at")) ? null : r.GetDateTime(r.GetOrdinal("last_location_at")),
                        ReceivingRemarks = null
                    };
                    return new { Transport = transport, FmOrderId = fmOrderId, SessionId = sessionId };
                },
                ct);

            if (dispatchResult == null) return null;

            var points = new List<PurchaseTrackingPointDto>();
            if (!string.IsNullOrWhiteSpace(dispatchResult.SessionId))
            {
                points = await _db.ProcAsync(
                    "sp_vp_purchase_farmer_tracking_points_get",
                    new (string, object?)[]
                    {
                        ("p_order_id", dispatchResult.FmOrderId),
                        ("p_session_id", dispatchResult.SessionId)
                    },
                    ReadTrackingPointsAsync,
                    ct);
            }

            return new PurchaseTransportTrackingResponseDto
            {
                Transport = dispatchResult.Transport,
                Points = points
            };
        }

        public async Task<PurchaseTransportTrackingResponseDto?> GetMiddlemanPurchaseTransportTrackingAsync(
            long vendorId, long purchaseId, CancellationToken ct)
        {
            var transport = await _db.ProcAsync(
                "sp_mv_order_tracking_get_for_vendor",
                new (string, object?)[]
                {
                    ("p_vendor_id", vendorId),
                    ("p_purchase_id", purchaseId)
                },
                async r =>
                {
                    if (!await r.ReadAsync(ct)) return null;
                    var sessionId = r.IsDBNull(r.GetOrdinal("tracking_session_id")) ? null : r.GetString(r.GetOrdinal("tracking_session_id"));
                    return new PurchaseTransportDto
                    {
                        Id = r.GetInt64(r.GetOrdinal("id")),
                        PurchaseId = r.GetInt64(r.GetOrdinal("purchase_id")),
                        PurchaseCode = r.IsDBNull(r.GetOrdinal("purchase_code")) ? null : r.GetString(r.GetOrdinal("purchase_code")),
                        TransporterName = r.GetString(r.GetOrdinal("transporter_name")),
                        VehicleNumber = r.GetString(r.GetOrdinal("vehicle_number")),
                        DriverName = r.GetString(r.GetOrdinal("driver_name")),
                        DriverContact = r.GetString(r.GetOrdinal("driver_contact")),
                        LrNumber = r.GetString(r.GetOrdinal("lr_number")),
                        DispatchDate = r.GetDateTime(r.GetOrdinal("dispatch_date")).ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture),
                        ExpectedDeliveryDate = r.GetDateTime(r.GetOrdinal("expected_delivery_date")).ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture),
                        TransportCharges = r.GetDecimal(r.GetOrdinal("transport_charges")),
                        Notes = r.IsDBNull(r.GetOrdinal("notes")) ? null : r.GetString(r.GetOrdinal("notes")),
                        ShipmentStatus = r.GetString(r.GetOrdinal("shipment_status")),
                        DispatchedAt = r.IsDBNull(r.GetOrdinal("dispatched_at")) ? null : r.GetDateTime(r.GetOrdinal("dispatched_at")),
                        DeliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? null : r.GetDateTime(r.GetOrdinal("delivered_at")),
                        TrackingStatus = r.GetString(r.GetOrdinal("tracking_status")),
                        TrackingSessionId = sessionId,
                        TrackingStartedAt = r.IsDBNull(r.GetOrdinal("tracking_started_at")) ? null : r.GetDateTime(r.GetOrdinal("tracking_started_at")),
                        TrackingPausedAt = r.IsDBNull(r.GetOrdinal("tracking_paused_at")) ? null : r.GetDateTime(r.GetOrdinal("tracking_paused_at")),
                        TrackingStoppedAt = r.IsDBNull(r.GetOrdinal("tracking_stopped_at")) ? null : r.GetDateTime(r.GetOrdinal("tracking_stopped_at")),
                        LastLatitude = r.IsDBNull(r.GetOrdinal("last_latitude")) ? null : r.GetDecimal(r.GetOrdinal("last_latitude")),
                        LastLongitude = r.IsDBNull(r.GetOrdinal("last_longitude")) ? null : r.GetDecimal(r.GetOrdinal("last_longitude")),
                        LastLocationAt = r.IsDBNull(r.GetOrdinal("last_location_at")) ? null : r.GetDateTime(r.GetOrdinal("last_location_at")),
                        ReceivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString(r.GetOrdinal("receiving_remarks"))
                    };
                },
                ct);

            if (transport == null) return null;

            var points = new List<PurchaseTrackingPointDto>();
            if (!string.IsNullOrWhiteSpace(transport.TrackingSessionId))
            {
                points = await _db.ProcAsync(
                    "sp_mv_order_tracking_points_get",
                    new (string, object?)[]
                    {
                        ("p_purchase_id", purchaseId),
                        ("p_session_id", transport.TrackingSessionId)
                    },
                    ReadTrackingPointsAsync,
                    ct);
            }

            return new PurchaseTransportTrackingResponseDto
            {
                Transport = transport,
                Points = points
            };
        }

        public Task<ConfirmGoodsReceiptResultDto?> ConfirmMiddlemanGoodsReceiptAsync(
            long vendorId, long purchaseId, string? remarks, CancellationToken ct) =>
            _db.ProcAsync(
                "sp_mv_order_vendor_confirm_receipt",
                new (string, object?)[]
                {
                    ("p_vendor_id", vendorId),
                    ("p_purchase_id", purchaseId),
                    ("p_remarks", remarks)
                },
                async r =>
                {
                    if (!await r.ReadAsync(ct)) return null;
                    return new ConfirmGoodsReceiptResultDto
                    {
                        PurchaseId = r.GetInt64(r.GetOrdinal("purchase_id")),
                        ShipmentStatus = r.GetString(r.GetOrdinal("shipment_status")),
                        TrackingStatus = r.GetString(r.GetOrdinal("tracking_status")),
                        DeliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? null : r.GetDateTime(r.GetOrdinal("delivered_at")),
                        ReceivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString(r.GetOrdinal("receiving_remarks"))
                    };
                },
                ct);

        public Task<ConfirmGoodsReceiptResultDto?> ConfirmFarmerGoodsReceiptAsync(
            long purchaseId, string? purchaseCode, string? remarks, CancellationToken ct) =>
            _db.ProcAsync(
                "sp_vp_purchase_farmer_confirm_receipt",
                new (string, object?)[]
                {
                    ("p_purchase_code", purchaseCode ?? string.Empty),
                    ("p_purchase_id", purchaseId),
                    ("p_remarks", remarks)
                },
                async r =>
                {
                    if (!await r.ReadAsync(ct)) return null;
                    return new ConfirmGoodsReceiptResultDto
                    {
                        PurchaseId = r.GetInt64(r.GetOrdinal("purchase_id")),
                        ShipmentStatus = r.GetString(r.GetOrdinal("shipment_status")),
                        TrackingStatus = r.GetString(r.GetOrdinal("tracking_status")),
                        DeliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? null : r.GetDateTime(r.GetOrdinal("delivered_at")),
                        ReceivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString(r.GetOrdinal("receiving_remarks"))
                    };
                },
                ct);

        private static async Task<List<PurchaseTrackingPointDto>> ReadTrackingPointsAsync(System.Data.Common.DbDataReader reader)
        {
            var points = new List<PurchaseTrackingPointDto>();
            var latOrd = reader.GetOrdinal("latitude");
            var lngOrd = reader.GetOrdinal("longitude");
            var recOrd = reader.GetOrdinal("recorded_at");
            while (await reader.ReadAsync())
            {
                points.Add(new PurchaseTrackingPointDto
                {
                    Latitude = reader.GetDecimal(latOrd),
                    Longitude = reader.GetDecimal(lngOrd),
                    RecordedAt = reader.GetDateTime(recOrd)
                });
            }
            return points;
        }
    }
}
