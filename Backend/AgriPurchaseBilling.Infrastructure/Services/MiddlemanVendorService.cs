using System;
using System.Collections.Generic;
using System.Data;
using System.Data.Common;
using System.Linq;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanVendorService : IMiddlemanVendorService
    {
        private readonly AppDbContext _context;
        private readonly IMiddlemanInventoryService _inventoryService;

        public MiddlemanVendorService(AppDbContext context, IMiddlemanInventoryService inventoryService)
        {
            _context = context;
            _inventoryService = inventoryService;
        }

        public async Task<MiddlemanVendorPageDto> GetVendorsAsync(long middlemanId, MiddlemanVendorQueryDto query)
        {

            // Fetch portal registered vendors (projected to required columns)
            var portalVendors = await _context.Users
                .AsNoTracking()
                .Where(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Vendor)
                .Select(u => new
                {
                    u.Id,
                    u.FullName,
                    u.Mobile,
                    u.Email,
                    u.IsActive,
                    u.CreatedAt,
                    u.UpdatedAt,
                    VendorCode = u.Vendor != null ? u.Vendor.VendorCode : null
                })
                .ToListAsync();

            var vendorProfiles = await _context.VendorProfiles
                .AsNoTracking()
                .Select(p => new
                {
                    p.Mobile,
                    p.VendorCode,
                    p.BusinessName,
                    p.OwnerName,
                    p.BusinessType,
                    p.Gstin,
                    p.BusinessAddress,
                    p.District,
                    p.State,
                    p.PinCode
                })
                .ToListAsync();

            var profilesByMobile = vendorProfiles
                .GroupBy(p => p.Mobile, StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            // Fetch offline Middleman vendors
            var offlineVendors = await _context.MiddlemanVendors
                .AsNoTracking()
                .Where(x => x.MiddlemanId == middlemanId)
                .ToListAsync();

            var list = new List<MiddlemanVendorDto>(portalVendors.Count + offlineVendors.Count);
            var seenMobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var u in portalVendors)
            {
                var mob = u.Mobile ?? string.Empty;
                seenMobiles.Add(mob);

                profilesByMobile.TryGetValue(mob, out var profile);

                list.Add(new MiddlemanVendorDto
                {
                    Id = u.Id,
                    MiddlemanId = middlemanId,
                    VendorId = u.VendorCode ?? profile?.VendorCode ?? $"VEN-{u.Id:D4}",
                    BusinessName = profile?.BusinessName ?? u.FullName,
                    OwnerName = profile?.OwnerName ?? u.FullName,
                    Mobile = mob,
                    Email = u.Email,
                    BusinessType = profile?.BusinessType ?? "Wholesaler",
                    GstNumber = profile?.Gstin,
                    Address = profile?.BusinessAddress,
                    District = profile?.District ?? string.Empty,
                    State = profile?.State ?? "Andhra Pradesh",
                    PinCode = profile?.PinCode,
                    TotalPurchases = 0,
                    TotalPurchaseValue = 0m,
                    OutstandingReceivables = 0m,
                    Status = u.IsActive ? "Active" : "Inactive",
                    Role = "Vendor",
                    UserType = "Vendor",
                    SourcePortal = "Vendor Portal",
                    CreatedAt = u.CreatedAt,
                    UpdatedAt = u.UpdatedAt
                });
            }

            foreach (var mv in offlineVendors)
            {
                var mob = mv.Mobile ?? string.Empty;
                if (!string.IsNullOrWhiteSpace(mob) && seenMobiles.Contains(mob))
                {
                    continue; // Skip duplicate, portal registration takes precedence
                }
                seenMobiles.Add(mob);

                var dto = MapToDto(mv);
                dto.SourcePortal = "Middleman Offline";
                list.Add(dto);
            }

            var queryable = list.AsEnumerable();

            // Filter: Business Type
            if (!string.IsNullOrWhiteSpace(query.Type) && !string.Equals(query.Type, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var t = query.Type.Trim().ToLower();
                queryable = queryable.Where(x => x.BusinessType != null && x.BusinessType.ToLower() == t);
            }

            // Filter: District
            if (!string.IsNullOrWhiteSpace(query.District) && !string.Equals(query.District, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var d = query.District.Trim().ToLower();
                queryable = queryable.Where(x => x.District.ToLower() == d);
            }

            // Search Filter
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                var s = query.Search.Trim().ToLower();
                queryable = queryable.Where(x =>
                    x.BusinessName.ToLower().Contains(s) ||
                    x.VendorId.ToLower().Contains(s) ||
                    x.OwnerName.ToLower().Contains(s) ||
                    x.Mobile.Contains(s) ||
                    (x.GstNumber != null && x.GstNumber.ToLower().Contains(s)) ||
                    x.District.ToLower().Contains(s));
            }

            var totalItems = queryable.Count();
            var page = query.Page <= 0 ? 1 : query.Page;
            var pageSize = query.PageSize <= 0 ? 1000 : query.PageSize;

            var items = queryable
                .OrderByDescending(x => x.CreatedAt)
                .Skip((page - 1) * pageSize)
                .Take(pageSize)
                .ToList();

            var vendorIds = items.Select(x => x.VendorId).ToList();
            if (vendorIds.Count > 0)
            {
                var dues = await _context.MiddlemanLedgers.AsNoTracking()
                    .Where(l => l.MiddlemanId == middlemanId && l.PartyCategory == "Vendor" && vendorIds.Contains(l.PartyId ?? string.Empty))
                    .GroupBy(l => l.PartyId!)
                    .Select(g => new
                    {
                        PartyId = g.Key,
                        TotalCount = g.Count(),
                        TotalValue = g.Sum(x => x.Debit),
                        TotalReceived = g.Sum(x => x.SettledAmount),
                        TotalDue = g.Sum(x => x.OutstandingAmount),
                        Unpaid = g.Count(x => x.OutstandingAmount > 0 && x.SettledAmount == 0),
                        Partial = g.Count(x => x.OutstandingAmount > 0 && x.SettledAmount > 0),
                        Paid = g.Count(x => x.OutstandingAmount <= 0.001m && (x.Debit > 0 || x.Credit > 0))
                    })
                    .ToDictionaryAsync(x => x.PartyId, x => x, StringComparer.OrdinalIgnoreCase);

                foreach (var dto in items)
                {
                    if (dues.TryGetValue(dto.VendorId, out var dueStat))
                    {
                        if (dueStat.TotalCount > 0) dto.TotalPurchases = dueStat.TotalCount;
                        if (dueStat.TotalValue > 0) dto.TotalPurchaseValue = dueStat.TotalValue;
                        dto.TotalReceived = dueStat.TotalReceived;
                        dto.OutstandingReceivables = dueStat.TotalDue;
                        dto.UnpaidCount = dueStat.Unpaid;
                        dto.PartiallyPaidCount = dueStat.Partial;
                        dto.PaidCount = dueStat.Paid;
                    }
                }
            }

            return new MiddlemanVendorPageDto
            {
                Items = items,
                TotalItems = totalItems,
                Page = page,
                PageSize = pageSize,
            };
        }

        public async Task<MiddlemanVendorDto?> GetVendorByIdAsync(long middlemanId, string vendorId)
        {

            // 1. Check in Portal Vendors
            if (long.TryParse(vendorId, out var uid))
            {
                var portalUser = await _context.Users
                    .AsNoTracking()
                    .Include(u => u.Vendor)
                    .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Vendor && (u.Id == uid || (u.Vendor != null && u.Vendor.VendorCode == vendorId)));
                if (portalUser != null)
                {
                    var profile = await _context.VendorProfiles.AsNoTracking().FirstOrDefaultAsync(p => p.Mobile == portalUser.Mobile);
                    return new MiddlemanVendorDto
                    {
                        Id = portalUser.Id,
                        MiddlemanId = middlemanId,
                        VendorId = portalUser.Vendor?.VendorCode ?? profile?.VendorCode ?? $"VEN-{portalUser.Id:D4}",
                        BusinessName = profile?.BusinessName ?? portalUser.FullName,
                        OwnerName = profile?.OwnerName ?? portalUser.FullName,
                        Mobile = portalUser.Mobile,
                        Email = portalUser.Email,
                        BusinessType = profile?.BusinessType ?? "Wholesaler",
                        GstNumber = profile?.Gstin,
                        Address = profile?.BusinessAddress,
                        District = profile?.District ?? string.Empty,
                        State = profile?.State ?? "Andhra Pradesh",
                        PinCode = profile?.PinCode,
                        Status = portalUser.IsActive ? "Active" : "Inactive",
                        Role = "Vendor",
                        UserType = "Vendor",
                        SourcePortal = "Vendor Portal",
                        CreatedAt = portalUser.CreatedAt,
                        UpdatedAt = portalUser.UpdatedAt
                    };
                }
            }
            else
            {
                var portalUser = await _context.Users
                    .AsNoTracking()
                    .Include(u => u.Vendor)
                    .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Vendor && u.Vendor != null && u.Vendor.VendorCode == vendorId);
                if (portalUser != null)
                {
                    var profile = await _context.VendorProfiles.AsNoTracking().FirstOrDefaultAsync(p => p.Mobile == portalUser.Mobile);
                    return new MiddlemanVendorDto
                    {
                        Id = portalUser.Id,
                        MiddlemanId = middlemanId,
                        VendorId = portalUser.Vendor?.VendorCode ?? profile?.VendorCode ?? $"VEN-{portalUser.Id:D4}",
                        BusinessName = profile?.BusinessName ?? portalUser.FullName,
                        OwnerName = profile?.OwnerName ?? portalUser.FullName,
                        Mobile = portalUser.Mobile,
                        Email = portalUser.Email,
                        BusinessType = profile?.BusinessType ?? "Wholesaler",
                        GstNumber = profile?.Gstin,
                        Address = profile?.BusinessAddress,
                        District = profile?.District ?? string.Empty,
                        State = profile?.State ?? "Andhra Pradesh",
                        PinCode = profile?.PinCode,
                        Status = portalUser.IsActive ? "Active" : "Inactive",
                        Role = "Vendor",
                        UserType = "Vendor",
                        SourcePortal = "Vendor Portal",
                        CreatedAt = portalUser.CreatedAt,
                        UpdatedAt = portalUser.UpdatedAt
                    };
                }
            }

            // 2. Check offline Middleman vendors
            var vendor = await _context.MiddlemanVendors
                .AsNoTracking()
                .FirstOrDefaultAsync(x =>
                    x.MiddlemanId == middlemanId &&
                    (x.VendorId == vendorId || x.Id.ToString() == vendorId));

            if (vendor == null) return null;

            var dto = MapToDto(vendor);
            var due = await _context.MiddlemanLedgers.AsNoTracking()
                .Where(l => l.PartyCategory == "Vendor" && (l.PartyId == vendor.VendorId || l.PartyName == vendor.BusinessName))
                .SumAsync(l => l.OutstandingAmount);
            dto.OutstandingReceivables = due;
            return dto;
        }

        public async Task<MiddlemanVendorDto> RegisterVendorAsync(long middlemanId, RegisterVendorRequest request)
        {
            var nextNum = 1;
            var lastVendor = await _context.MiddlemanVendors
                .OrderByDescending(x => x.Id)
                .FirstOrDefaultAsync();

            if (lastVendor != null && lastVendor.VendorId.StartsWith("VEN-"))
            {
                if (int.TryParse(lastVendor.VendorId.Substring(4), out var num))
                {
                    nextNum = num + 1;
                }
            }

            var vendorCode = $"VEN-{nextNum:D4}";

            var entity = new MiddlemanVendor
            {
                MiddlemanId = middlemanId,
                VendorId = vendorCode,
                BusinessName = request.BusinessName.Trim(),
                OwnerName = request.OwnerName.Trim(),
                Mobile = request.Mobile.Trim(),
                Email = request.Email?.Trim(),
                BusinessType = !string.IsNullOrWhiteSpace(request.BusinessType) ? request.BusinessType.Trim() : "Wholesaler",
                GstNumber = request.GstNumber?.Trim(),
                Address = request.Address?.Trim(),
                District = request.District.Trim(),
                State = !string.IsNullOrWhiteSpace(request.State) ? request.State.Trim() : "Andhra Pradesh",
                PinCode = request.PinCode?.Trim(),
                TotalPurchases = 0,
                TotalPurchaseValue = 0,
                OutstandingReceivables = 0,
                Status = "Active",
                Notes = request.Notes?.Trim(),
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow,
            };

            _context.MiddlemanVendors.Add(entity);
            await _context.SaveChangesAsync();

            return MapToDto(entity);
        }

        public async Task<MiddlemanVendorDto?> UpdateVendorAsync(long middlemanId, string vendorId, UpdateVendorRequest request)
        {
            var entity = await _context.MiddlemanVendors
                .FirstOrDefaultAsync(x =>
                    x.MiddlemanId == middlemanId &&
                    (x.VendorId == vendorId || x.Id.ToString() == vendorId));

            if (entity == null) return null;

            if (!string.IsNullOrWhiteSpace(request.BusinessName)) entity.BusinessName = request.BusinessName.Trim();
            if (!string.IsNullOrWhiteSpace(request.OwnerName)) entity.OwnerName = request.OwnerName.Trim();
            if (!string.IsNullOrWhiteSpace(request.Mobile)) entity.Mobile = request.Mobile.Trim();
            if (request.Email != null) entity.Email = request.Email.Trim();
            if (!string.IsNullOrWhiteSpace(request.BusinessType)) entity.BusinessType = request.BusinessType.Trim();
            if (request.GstNumber != null) entity.GstNumber = request.GstNumber.Trim();
            if (request.Address != null) entity.Address = request.Address.Trim();
            if (!string.IsNullOrWhiteSpace(request.District)) entity.District = request.District.Trim();
            if (!string.IsNullOrWhiteSpace(request.State)) entity.State = request.State.Trim();
            if (request.PinCode != null) entity.PinCode = request.PinCode.Trim();
            if (!string.IsNullOrWhiteSpace(request.Status)) entity.Status = request.Status.Trim();
            if (request.Notes != null) entity.Notes = request.Notes.Trim();

            entity.UpdatedAt = DateTime.UtcNow;

            await _context.SaveChangesAsync();
            return MapToDto(entity);
        }

        public async Task<bool> DeleteVendorAsync(long middlemanId, string vendorId)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteVendor",
                ("p_middleman_id", middlemanId),
                ("p_vendor_id", vendorId?.Trim() ?? string.Empty));
            return true;
        }

        public async Task<MiddlemanVendorHistoryDto> GetVendorHistoryAsync(long middlemanId, string vendorId)
        {
            var resolvedVendor = await GetVendorByIdAsync(middlemanId, vendorId);
            var vCode = resolvedVendor?.VendorId ?? vendorId;
            var vName = resolvedVendor?.BusinessName ?? resolvedVendor?.OwnerName ?? vendorId;
            var vMob = NormalizeMobile(resolvedVendor?.Mobile);

            var (sales, ledgers) = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_Middleman_GetVendorHistory",
                async reader =>
                {
                    var saleList = new List<MiddlemanVendorSaleDto>();
                    while (await reader.ReadAsync())
                    {
                        var total = Convert.ToDecimal(reader["total_amount"]);
                        var paid = Convert.ToDecimal(reader["paid_amount"]);
                        var outstanding = Convert.ToDecimal(reader["outstanding_amount"]);
                        var payStatus = outstanding <= 0.001m && total > 0 ? "Paid" : (paid > 0 ? "Partially Paid" : "Unpaid");
                        saleList.Add(new MiddlemanVendorSaleDto
                        {
                            Id = Convert.ToInt64(reader["id"]),
                            MiddlemanId = Convert.ToInt64(reader["middleman_id"]),
                            SaleId = reader["sale_id"]?.ToString() ?? string.Empty,
                            VendorId = reader["vendor_id"]?.ToString() ?? string.Empty,
                            VendorName = reader["vendor_name"]?.ToString() ?? string.Empty,
                            OwnerName = reader["owner_name"] == DBNull.Value ? null : reader["owner_name"].ToString(),
                            Mobile = reader["mobile"] == DBNull.Value ? null : reader["mobile"].ToString(),
                            BusinessName = reader["business_name"] == DBNull.Value ? null : reader["business_name"].ToString(),
                            CropName = reader["crop_name"]?.ToString() ?? string.Empty,
                            Variety = reader["variety"]?.ToString() ?? "Standard",
                            QualityGrade = reader["quality_grade"]?.ToString() ?? "Grade A",
                            Quantity = Convert.ToDecimal(reader["quantity"]),
                            Unit = reader["unit"]?.ToString() ?? "Quintal",
                            Rate = Convert.ToDecimal(reader["rate"]),
                            Subtotal = Convert.ToDecimal(reader["subtotal"]),
                            TransportationCharges = Convert.ToDecimal(reader["transportation_charges"]),
                            OtherCharges = Convert.ToDecimal(reader["other_charges"]),
                            TotalAmount = total,
                            SalesDate = Convert.ToDateTime(reader["sales_date"]),
                            ExpectedDeliveryDate = reader["expected_delivery_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["expected_delivery_date"]),
                            ExpectedPaymentDate = reader["expected_payment_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["expected_payment_date"]),
                            DeliveryLocation = reader["delivery_location"] == DBNull.Value ? null : reader["delivery_location"].ToString(),
                            OtpStatus = reader["otp_status"]?.ToString() ?? "Pending OTP",
                            ConfirmationDate = reader["confirmation_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["confirmation_date"]),
                            Status = reader["status"]?.ToString() ?? "Pending Confirmation",
                            OrderSource = reader["order_source"]?.ToString() ?? "Middleman Portal",
                            RejectionReason = reader["rejection_reason"] == DBNull.Value ? null : reader["rejection_reason"].ToString(),
                            DecisionAt = reader["decision_at"] == DBNull.Value ? null : Convert.ToDateTime(reader["decision_at"]),
                            Notes = reader["notes"] == DBNull.Value ? null : reader["notes"].ToString(),
                            PaidAmount = paid,
                            OutstandingAmount = outstanding,
                            PaymentStatus = payStatus,
                            CreatedAt = Convert.ToDateTime(reader["created_at"]),
                            UpdatedAt = Convert.ToDateTime(reader["updated_at"]),
                        });
                    }

                    var ledgerList = new List<MiddlemanLedgerDto>();
                    if (await reader.NextResultAsync())
                    {
                        while (await reader.ReadAsync())
                        {
                            var settled = Convert.ToDecimal(reader["settled_amount"]);
                            var outAmt = Convert.ToDecimal(reader["outstanding_amount"]);
                            ledgerList.Add(new MiddlemanLedgerDto
                            {
                                Id = Convert.ToInt64(reader["id"]),
                                LedgerId = reader["ledger_code"]?.ToString() ?? string.Empty,
                                Date = Convert.ToDateTime(reader["date"]).ToString("yyyy-MM-dd"),
                                TransactionId = reader["transaction_id"] == DBNull.Value ? null : reader["transaction_id"].ToString(),
                                Category = reader["category"]?.ToString() ?? "Vendor Sale",
                                Description = reader["description"] == DBNull.Value ? null : reader["description"].ToString(),
                                PartyId = reader["party_id"] == DBNull.Value ? null : reader["party_id"].ToString(),
                                PartyName = reader["party_name"] == DBNull.Value ? null : reader["party_name"].ToString(),
                                PartyCategory = reader["party_category"]?.ToString() ?? "Vendor",
                                Debit = Convert.ToDecimal(reader["debit"]),
                                Credit = Convert.ToDecimal(reader["credit"]),
                                ProcessingExpenses = Convert.ToDecimal(reader["processing_expenses"]),
                                SettledAmount = settled,
                                OutstandingAmount = outAmt,
                                ExpectedPaymentDate = reader["expected_payment_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["expected_payment_date"]).ToString("yyyy-MM-dd"),
                                Status = outAmt <= 0 ? "Paid" : (settled > 0 ? "Partially Paid" : "Unpaid"),
                            });
                        }
                    }

                    return (saleList, ledgerList);
                },
                ("p_middleman_id", middlemanId),
                ("p_vendor_code", vCode),
                ("p_vendor_name", vName),
                ("p_mobile_last10", vMob));

            var (mmProfile, _, mmMobiles) = await ResolveMiddlemanIdentityAsync(middlemanId);
            var seenCodes = sales.Select(s => s.SaleId.Trim()).ToHashSet(StringComparer.OrdinalIgnoreCase);
            var portalSales = await ReadVendorPortalPurchasesForMiddlemanAsync(middlemanId, mmMobiles, null, mmProfile?.MiddlemanPortalId);
            foreach (var vs in portalSales)
            {
                bool matches = string.Equals(vs.VendorId, vCode, StringComparison.OrdinalIgnoreCase) ||
                               string.Equals(vs.BusinessName, vName, StringComparison.OrdinalIgnoreCase) ||
                               string.Equals(vs.VendorName, vName, StringComparison.OrdinalIgnoreCase) ||
                               (!string.IsNullOrEmpty(vMob) && NormalizeMobile(vs.Mobile) == vMob);
                if (matches && seenCodes.Add(vs.SaleId.Trim()))
                {
                    sales.Add(vs);
                }
            }

            return new MiddlemanVendorHistoryDto
            {
                VendorId = vCode,
                VendorName = vName,
                Sales = sales.OrderByDescending(s => s.SalesDate).ThenByDescending(s => s.Id).ToList(),
                LedgerEntries = ledgers
            };
        }

        private static string NormalizeMobile(string? mobile)
        {
            if (string.IsNullOrWhiteSpace(mobile)) return string.Empty;
            var digits = new string(mobile.Where(char.IsDigit).ToArray());
            return digits.Length > 10 ? digits[^10..] : digits;
        }

        private static void AddParam(DbCommand cmd, string name, object? value)
        {
            var p = cmd.CreateParameter();
            p.ParameterName = name;
            p.Value = value ?? DBNull.Value;
            cmd.Parameters.Add(p);
        }

        private async Task<(MiddlemanProfile? Profile, User? User, HashSet<string> Mobiles)> ResolveMiddlemanIdentityAsync(long middlemanId)
        {
            var mobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var profile = await _context.MiddlemanProfiles.AsNoTracking()
                .FirstOrDefaultAsync(p => p.UserId == middlemanId || p.Id == middlemanId);
            if (profile != null)
            {
                var m = NormalizeMobile(profile.Mobile);
                if (!string.IsNullOrEmpty(m)) mobiles.Add(m);
            }

            var user = await _context.Users.AsNoTracking()
                .FirstOrDefaultAsync(u => u.Id == middlemanId);
            if (user != null)
            {
                var m = NormalizeMobile(user.Mobile);
                if (!string.IsNullOrEmpty(m)) mobiles.Add(m);
            }
            return (profile, user, mobiles);
        }

        private async Task<(long VendorTableId, User? User, Vendor? Vendor, VendorProfile? Profile)> ResolvePortalVendorAsync(string? vendorIdOrCode, string? mobile)
        {
            var cleanId = vendorIdOrCode?.Trim() ?? string.Empty;
            var normMobile = NormalizeMobile(mobile);

            User? portalUser = null;
            if (!string.IsNullOrEmpty(cleanId))
            {
                if (long.TryParse(cleanId, out var numericId))
                {
                    portalUser = await _context.Users.AsNoTracking().Include(u => u.Vendor)
                        .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Vendor &&
                                                  (u.Id == numericId || (u.Vendor != null && (u.Vendor.Id == numericId || u.Vendor.VendorCode == cleanId))));
                }
                else
                {
                    portalUser = await _context.Users.AsNoTracking().Include(u => u.Vendor)
                        .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Vendor &&
                                                  u.Vendor != null && u.Vendor.VendorCode == cleanId);
                }
            }

            if (portalUser == null && !string.IsNullOrEmpty(cleanId))
            {
                var vpByCode = await _context.VendorProfiles.AsNoTracking()
                    .FirstOrDefaultAsync(p => p.VendorCode == cleanId);
                if (vpByCode != null)
                {
                    var vpNorm = NormalizeMobile(vpByCode.Mobile);
                    var allVendorUsers = await _context.Users.AsNoTracking().Include(u => u.Vendor)
                        .Where(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Vendor).ToListAsync();
                    portalUser = allVendorUsers.FirstOrDefault(u =>
                        (u.Vendor != null && u.Vendor.Id == vpByCode.VendorId) ||
                        (!string.IsNullOrEmpty(vpNorm) && NormalizeMobile(u.Mobile) == vpNorm));
                    if (portalUser == null && vpByCode.VendorId.HasValue && vpByCode.VendorId.Value > 0)
                    {
                        return (vpByCode.VendorId.Value, null, null, vpByCode);
                    }
                }
            }

            if (portalUser == null && !string.IsNullOrEmpty(normMobile))
            {
                var allVendorUsers = await _context.Users.AsNoTracking().Include(u => u.Vendor)
                    .Where(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Vendor).ToListAsync();
                portalUser = allVendorUsers.FirstOrDefault(u => NormalizeMobile(u.Mobile) == normMobile);
            }

            if (portalUser == null) return (0, null, null, null);

            VendorProfile? profile = null;
            if (!string.IsNullOrWhiteSpace(portalUser.Mobile))
            {
                profile = await _context.VendorProfiles.AsNoTracking()
                    .FirstOrDefaultAsync(p => p.Mobile == portalUser.Mobile || (portalUser.Vendor != null && p.VendorId == portalUser.Vendor.Id));
            }

            long vendorTableId = portalUser.Vendor?.Id ?? profile?.VendorId ?? 0;
            return (vendorTableId, portalUser, portalUser.Vendor, profile);
        }

        private static readonly HashSet<string> ConfirmedVendorOrderStatuses = new(StringComparer.OrdinalIgnoreCase)
        {
            "Accepted", "Confirmed", "Processing", "Packed", "Shipped", "Dispatched", "In Transit", "Delivered", "Completed"
        };

        private static bool IsConfirmedVendorOrder(string? orderStatus, string? otpStatus) =>
            (!string.IsNullOrWhiteSpace(orderStatus) && ConfirmedVendorOrderStatuses.Contains(orderStatus.Trim())) ||
            string.Equals(otpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(otpStatus, "Verified", StringComparison.OrdinalIgnoreCase);

        private async Task<List<MiddlemanVendorSaleDto>> ReadVendorPortalPurchasesForMiddlemanAsync(
            long middlemanId,
            HashSet<string> mmMobiles,
            IReadOnlyDictionary<string, string>? preloadedOtpStatusByCode = null,
            string? middlemanCode = null)
        {
            var results = new List<MiddlemanVendorSaleDto>();

            try
            {
                var conn = _context.Database.GetDbConnection();
                bool openedHere = conn.State != ConnectionState.Open;
                if (openedHere) await conn.OpenAsync();

                try
                {
                    var vendorIds = new HashSet<long>();
                    var rawRows = new List<(long Id, long VendorTableId, string PurchaseCode, string CropName, string Variety, decimal Qty, string Unit, decimal Rate, decimal Total, decimal Due, string PayStatus, DateTime PurchaseDate, DateTime CreatedAt, string OrderStatus, string? RejectionReason, DateTime? DecisionAt, long? DecisionByUserId)>();
                    var cleanMmCode = middlemanCode?.Trim();

                    await using (var cmd = conn.CreateCommand())
                    {
                        cmd.Transaction = _context.Database.CurrentTransaction?.GetDbTransaction();
                        cmd.CommandText = @"
                            SELECT p.Id, vm.VendorId, p.PurchaseCode, p.CropName, p.CropVariety,
                                   p.Quantity, p.Unit, p.RatePerUnit, p.TotalAmount, p.DueAmount,
                                   p.PaymentStatus, p.PurchaseDate, p.CreatedAt, vm.MobileNumber,
                                   vm.MiddlemanCode, vml.MiddlemanId,
                                   p.OrderStatus, p.RejectionReason, p.DecisionAt, p.DecisionByUserId
                            FROM vendor_middleman_purchases p
                            INNER JOIN vendor_middlemen vm ON vm.Id = p.MiddlemanId
                            LEFT JOIN vendor_middleman_links vml
                                   ON vml.VendorMiddlemanId = vm.Id AND vml.MiddlemanId = @mid
                            WHERE COALESCE(p.PaymentStatus, '') <> 'Draft'
                            ORDER BY p.PurchaseDate DESC, p.Id DESC;";
                        var pMid = cmd.CreateParameter();
                        pMid.ParameterName = "@mid";
                        pMid.Value = middlemanId;
                        cmd.Parameters.Add(pMid);

                        await using var r = await cmd.ExecuteReaderAsync();
                        while (await r.ReadAsync())
                        {
                            var vmMob = r.IsDBNull(13) ? "" : r.GetString(13);
                            var vmCode = r.IsDBNull(14) ? "" : r.GetString(14);
                            long? linkedMid = r.IsDBNull(15) ? null : r.GetInt64(15);

                            bool matchedByMobile = mmMobiles.Count > 0 && mmMobiles.Contains(NormalizeMobile(vmMob));
                            bool matchedByCode = !string.IsNullOrWhiteSpace(cleanMmCode) &&
                                                 string.Equals(vmCode.Trim(), cleanMmCode, StringComparison.OrdinalIgnoreCase);
                            bool matchedByLink = linkedMid.HasValue && linkedMid.Value == middlemanId;

                            if (!matchedByMobile && !matchedByCode && !matchedByLink) continue;

                            long vId = r.GetInt64(1);
                            vendorIds.Add(vId);
                            rawRows.Add((
                                r.GetInt64(0),
                                vId,
                                r.IsDBNull(2) ? "" : r.GetString(2),
                                r.IsDBNull(3) ? "" : r.GetString(3),
                                r.IsDBNull(4) ? "Standard" : r.GetString(4),
                                r.GetDecimal(5),
                                r.IsDBNull(6) ? "Quintal" : r.GetString(6),
                                r.GetDecimal(7),
                                r.GetDecimal(8),
                                r.GetDecimal(9),
                                r.IsDBNull(10) ? "Pending" : r.GetString(10),
                                r.GetDateTime(11),
                                r.GetDateTime(12),
                                r.IsDBNull(16) ? "Pending" : r.GetString(16),
                                r.IsDBNull(17) ? null : r.GetString(17),
                                r.IsDBNull(18) ? null : r.GetDateTime(18),
                                r.IsDBNull(19) ? null : r.GetInt64(19)
                            ));
                        }
                    }

                    if (rawRows.Count == 0) return results;

                    var vendorsById = await _context.Vendors.AsNoTracking()
                        .Where(v => vendorIds.Contains(v.Id))
                        .Select(v => new
                        {
                            v.Id,
                            v.VendorCode,
                            UserFullName = v.User != null ? v.User.FullName : null,
                            UserMobile = v.User != null ? v.User.Mobile : null
                        })
                        .ToDictionaryAsync(v => v.Id);
                    var profilesByVendorId = (await _context.VendorProfiles.AsNoTracking()
                        .Where(p => p.VendorId.HasValue && vendorIds.Contains(p.VendorId.Value))
                        .Select(p => new
                        {
                            VendorId = p.VendorId!.Value,
                            p.VendorCode,
                            p.BusinessName,
                            p.OwnerName,
                            p.Mobile
                        })
                        .ToListAsync())
                        .GroupBy(p => p.VendorId)
                        .ToDictionary(g => g.Key, g => g.First());

                    var purchaseCodeKeys = rawRows.Select(r => r.PurchaseCode.Trim()).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                    var otpStatusByCode = preloadedOtpStatusByCode != null
                        ? new Dictionary<string, string>(preloadedOtpStatusByCode, StringComparer.OrdinalIgnoreCase)
                        : (await _context.VpOtpConfirmations.AsNoTracking()
                            .Where(o => o.PartyCategory == "Middleman" && purchaseCodeKeys.Contains(o.TransactionCode))
                            .Select(o => new { o.TransactionCode, o.OtpStatus })
                            .ToListAsync())
                            .GroupBy(o => o.TransactionCode.Trim(), StringComparer.OrdinalIgnoreCase)
                            .ToDictionary(g => g.Key, g => g.First().OtpStatus, StringComparer.OrdinalIgnoreCase);

                    foreach (var row in rawRows)
                    {
                        vendorsById.TryGetValue(row.VendorTableId, out var v);
                        profilesByVendorId.TryGetValue(row.VendorTableId, out var vp);
                        otpStatusByCode.TryGetValue(row.PurchaseCode.Trim(), out var otpSt);

                        bool isConfirmed = IsConfirmedVendorOrder(row.OrderStatus, otpSt);
                        bool isRejected =
                            !isConfirmed && (
                                string.Equals(row.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                                string.Equals(row.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                                string.Equals(otpSt, "Rejected", StringComparison.OrdinalIgnoreCase));
                        decimal paid = Math.Max(0m, row.Total - row.Due);
                        string paySt = row.Due <= 0.001m && row.Total > 0 ? "Paid" : (paid > 0 ? "Partially Paid" : "Unpaid");

                        results.Add(new MiddlemanVendorSaleDto
                        {
                            Id = row.Id,
                            MiddlemanId = middlemanId,
                            SaleId = row.PurchaseCode,
                            VendorId = v?.VendorCode ?? vp?.VendorCode ?? $"VEN-{row.VendorTableId:D4}",
                            VendorName = vp?.BusinessName ?? v?.UserFullName ?? "Portal Vendor",
                            OwnerName = vp?.OwnerName ?? v?.UserFullName,
                            Mobile = vp?.Mobile ?? v?.UserMobile,
                            BusinessName = vp?.BusinessName ?? v?.UserFullName ?? "Portal Vendor",
                            CropName = row.CropName,
                            Variety = row.Variety,
                            QualityGrade = "Grade A",
                            Quantity = row.Qty,
                            Unit = row.Unit,
                            Rate = row.Rate,
                            Subtotal = row.Total,
                            TotalAmount = row.Total,
                            SalesDate = row.PurchaseDate,
                            OtpStatus = isConfirmed ? "Confirmed" : (isRejected ? "Rejected" : "Pending OTP"),
                            ConfirmationDate = isConfirmed ? row.DecisionAt : null,
                            Status = isConfirmed ? "Completed" : (isRejected ? "Cancelled" : "Pending Confirmation"),
                            OrderSource = "Vendor Portal",
                            RejectionReason = row.RejectionReason,
                            DecisionAt = row.DecisionAt,
                            DecisionByUserId = row.DecisionByUserId,
                            PaidAmount = paid,
                            OutstandingAmount = row.Due,
                            PaymentStatus = paySt,
                            CreatedAt = row.CreatedAt,
                            UpdatedAt = row.DecisionAt ?? row.CreatedAt
                        });
                    }
                }
                finally
                {
                    if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
                }
            }
            catch { }

            return results;
        }

        private async Task SyncVendorSaleToVendorPortalAsync(
            long middlemanId,
            long portalVendorId,
            MiddlemanVendorSale sale,
            string confCode,
            string otpCode,
            DateTime expiryDate,
            MiddlemanProfile? mmProfile,
            User? mmUser,
            bool skipOtpDuplicateCheck = false)
        {
            if (portalVendorId <= 0) return;

            var mmFullName = mmProfile?.OwnerName ?? mmUser?.FullName ?? "Registered Middleman";
            var mmBusinessName = mmProfile?.RegisteredBusinessName ?? mmFullName;
            var mmMobile = !string.IsNullOrWhiteSpace(mmProfile?.Mobile) ? mmProfile.Mobile.Trim() : (mmUser?.Mobile?.Trim() ?? "0000000000");
            var mmEmail = mmProfile?.Email ?? mmUser?.Email;
            var mmCode = mmProfile?.MiddlemanPortalId ?? $"MID-{middlemanId:D4}";
            var mmNormMobile = NormalizeMobile(mmMobile);
            var now = DateTime.UtcNow;

            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync();

            try
            {
                var dbTx = _context.Database.CurrentTransaction?.GetDbTransaction();
                long vendorMiddlemanRowId = 0;

                // 1. Find existing vendor_middlemen link for this Vendor + Middleman mobile
                await using (var findCmd = conn.CreateCommand())
                {
                    findCmd.Transaction = dbTx;
                    findCmd.CommandText = "SELECT Id, MobileNumber FROM vendor_middlemen WHERE VendorId = @vid;";
                    AddParam(findCmd, "@vid", portalVendorId);
                    await using var r = await findCmd.ExecuteReaderAsync();
                    while (await r.ReadAsync())
                    {
                        var mob = r.IsDBNull(1) ? "" : r.GetString(1);
                        if (!string.IsNullOrEmpty(mmNormMobile) && NormalizeMobile(mob) == mmNormMobile)
                        {
                            vendorMiddlemanRowId = r.GetInt64(0);
                            break;
                        }
                    }
                }

                // 2. Auto-create vendor_middlemen row if not linked yet (satisfies FK_vendor_middleman_purchases_mid)
                if (vendorMiddlemanRowId <= 0)
                {
                    int existingCount = 0;
                    await using (var cntCmd = conn.CreateCommand())
                    {
                        cntCmd.Transaction = dbTx;
                        cntCmd.CommandText = "SELECT COUNT(*) FROM vendor_middlemen WHERE VendorId = @vid;";
                        AddParam(cntCmd, "@vid", portalVendorId);
                        existingCount = Convert.ToInt32(await cntCmd.ExecuteScalarAsync());
                    }
                    var vmCode = $"MID-{existingCount + 1:D4}";

                    await using (var insVm = conn.CreateCommand())
                    {
                        insVm.Transaction = dbTx;
                        insVm.CommandText = @"
                            INSERT INTO vendor_middlemen (
                                VendorId, MiddlemanCode, FullName, Email, MobileNumber, BusinessName,
                                Gstin, Pan, MarketYardLocation, District, State, PinCode,
                                BankAccountNumber, AccountHolderName, BankName, IfscCode, BranchName,
                                OpeningBalance, Status, RegisteredAt, CreatedAt, UpdatedAt
                            ) VALUES (
                                @vid, @code, @fname, @email, @mob, @bname,
                                @gst, @pan, @loc, @dist, @st, @pin,
                                @acc, @holder, @bank, @ifsc, @branch,
                                0.00, 'Active', @now, @now, @now
                            );
                            SELECT LAST_INSERT_ID();";
                        AddParam(insVm, "@vid", portalVendorId);
                        AddParam(insVm, "@code", vmCode);
                        AddParam(insVm, "@fname", mmFullName);
                        AddParam(insVm, "@email", mmEmail);
                        AddParam(insVm, "@mob", mmMobile);
                        AddParam(insVm, "@bname", mmBusinessName);
                        AddParam(insVm, "@gst", mmProfile?.Gstin ?? string.Empty);
                        AddParam(insVm, "@pan", string.Empty);
                        AddParam(insVm, "@loc", mmProfile?.PremisesAddress ?? mmProfile?.VillageArea ?? "Mandi Yard");
                        AddParam(insVm, "@dist", mmProfile?.District ?? "Guntur");
                        AddParam(insVm, "@st", mmProfile?.State ?? "Andhra Pradesh");
                        AddParam(insVm, "@pin", mmProfile?.PinCode);
                        AddParam(insVm, "@acc", mmProfile?.AccountNumber);
                        AddParam(insVm, "@holder", mmProfile?.AccountHolderName);
                        AddParam(insVm, "@bank", mmProfile?.BankName);
                        AddParam(insVm, "@ifsc", mmProfile?.IfscCode);
                        AddParam(insVm, "@branch", mmProfile?.BranchName);
                        AddParam(insVm, "@now", now);
                        vendorMiddlemanRowId = Convert.ToInt64(await insVm.ExecuteScalarAsync());
                    }
                }

                if (vendorMiddlemanRowId <= 0) return;

                // 2b. Ensure vendor_middleman_links maps VendorMiddlemanId -> Middleman Users.Id
                await using (var linkCmd = conn.CreateCommand())
                {
                    linkCmd.Transaction = dbTx;
                    linkCmd.CommandText = @"
                        INSERT IGNORE INTO vendor_middleman_links (VendorMiddlemanId, MiddlemanId, CreatedAt)
                        VALUES (@vmid, @mmuid, @now);";
                    AddParam(linkCmd, "@vmid", vendorMiddlemanRowId);
                    AddParam(linkCmd, "@mmuid", middlemanId);
                    AddParam(linkCmd, "@now", now);
                    await linkCmd.ExecuteNonQueryAsync();
                }

                // 3. Insert into vendor_middleman_purchases if PurchaseCode does not already exist
                await using (var insP = conn.CreateCommand())
                {
                    insP.Transaction = dbTx;
                    insP.CommandText = @"
                        INSERT INTO vendor_middleman_purchases (
                            MiddlemanId, PurchaseCode, BillNumber, CropName, CropVariety,
                            Quantity, Unit, RatePerUnit, TotalAmount, DueAmount,
                            PaymentStatus, PurchaseDate, CreatedAt
                        )
                        SELECT
                            @mid, @pcode, @bill, @crop, @var,
                            @qty, @unit, @rate, @total, @due,
                            'Pending', @pdate, @now
                        WHERE NOT EXISTS (
                            SELECT 1 FROM vendor_middleman_purchases WHERE PurchaseCode = @pcode
                        );";
                    AddParam(insP, "@mid", vendorMiddlemanRowId);
                    AddParam(insP, "@pcode", sale.SaleId);
                    AddParam(insP, "@bill", sale.SaleId);
                    AddParam(insP, "@crop", sale.CropName);
                    AddParam(insP, "@var", sale.Variety);
                    AddParam(insP, "@qty", sale.Quantity);
                    AddParam(insP, "@unit", sale.Unit);
                    AddParam(insP, "@rate", sale.Rate);
                    AddParam(insP, "@total", sale.TotalAmount);
                    AddParam(insP, "@due", sale.TotalAmount);
                    AddParam(insP, "@pdate", sale.SalesDate);
                    AddParam(insP, "@now", now);
                    await insP.ExecuteNonQueryAsync();
                }

                // 4. Insert into vendor_middleman_otp_logs
                await using (var insOtp = conn.CreateCommand())
                {
                    insOtp.Transaction = dbTx;
                    insOtp.CommandText = @"
                        INSERT INTO vendor_middleman_otp_logs (
                            MiddlemanId, OtpCode, Purpose, ActionDetails, Status, VerifiedAt, CreatedAt
                        ) VALUES (
                            @mid, @otp, 'Purchase Confirmation', @details, 'Pending', NULL, @now
                        );";
                    AddParam(insOtp, "@mid", vendorMiddlemanRowId);
                    AddParam(insOtp, "@otp", otpCode);
                    AddParam(insOtp, "@details", $"Sale {sale.SaleId}: {sale.Quantity} {sale.Unit} {sale.CropName}");
                    AddParam(insOtp, "@now", now);
                    await insOtp.ExecuteNonQueryAsync();
                }
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }

            // 5. Mirror into vp_otp_confirmations so it appears in Vendor Portal OTP Confirmations
            bool otpExists = !skipOtpDuplicateCheck && await _context.VpOtpConfirmations.AsNoTracking()
                .AnyAsync(o => o.TransactionCode == sale.SaleId);
            if (!otpExists)
            {
                _context.VpOtpConfirmations.Add(new VpOtpConfirmation
                {
                    VendorId = portalVendorId,
                    ConfirmationCode = confCode,
                    TransactionCode = sale.SaleId,
                    PartyCategory = "Middleman",
                    PartyName = mmBusinessName,
                    PartyCode = mmCode,
                    Mobile = mmMobile,
                    TransactionType = "Purchase",
                    Product = sale.CropName,
                    Quantity = sale.Quantity,
                    Unit = sale.Unit,
                    Amount = sale.TotalAmount,
                    OtpHash = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.HashSaltedSha256Otp(otpCode),
                    OtpStatus = "Pending",
                    Attempts = 0,
                    SentAt = now,
                    ExpiresAt = expiryDate,
                    CreatedAt = now,
                    UpdatedAt = now
                });
                await _context.SaveChangesAsync();
            }

            // 6. Notify Vendor Portal of incoming Middleman sale awaiting OTP confirmation (MV-3 / MV-6)
            try
            {
                await _context.Database.ExecuteSqlInterpolatedAsync($@"
                    INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
                    SELECT {portalVendorId}, {$"Middleman Sale Received - {sale.SaleId}"},
                           {$"{mmBusinessName} initiated sale {sale.SaleId} for {sale.Quantity:0.##} {sale.Unit} of {sale.CropName} (Rs. {sale.TotalAmount:N2}). OTP confirmation pending."},
                           'Purchase', 'High', {sale.SaleId}, '/vendor/confirmations', 0, {now}
                    WHERE NOT EXISTS (
                        SELECT 1 FROM `vp_notifications`
                         WHERE `vendor_id` = {portalVendorId}
                           AND `reference_code` = {sale.SaleId}
                           AND `category` = 'Purchase'
                    );");
            }
            catch
            {
                // Non-blocking notification
            }
        }

        public async Task<MiddlemanVendorSalePageDto> GetVendorSalesAsync(long middlemanId, MiddlemanVendorSaleQueryDto query)
        {
            var effectiveId = middlemanId;
            var rawSales = await _context.MiddlemanVendorSales
                .AsNoTracking()
                .Where(x => x.MiddlemanId == effectiveId)
                .OrderByDescending(x => x.SalesDate)
                .ThenByDescending(x => x.Id)
                .ToListAsync();

            var saleIds = rawSales.Select(x => x.SaleId).ToList();
            var ledgers = saleIds.Count > 0
                ? await _context.MiddlemanLedgers.AsNoTracking()
                    .Where(l => l.MiddlemanId == effectiveId && saleIds.Contains(l.TransactionId ?? string.Empty))
                    .Select(l => new { l.TransactionId, l.SettledAmount })
                    .ToListAsync()
                : new();
            var ledgerMap = ledgers
                .Where(l => !string.IsNullOrWhiteSpace(l.TransactionId))
                .GroupBy(l => l.TransactionId!.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            var payments = saleIds.Count > 0
                ? await _context.MiddlemanPayments.AsNoTracking()
                    .Where(p => p.MiddlemanId == effectiveId && saleIds.Contains(p.TransactionId))
                    .OrderBy(p => p.PaymentDate)
                    .ToListAsync()
                : new List<MiddlemanPayment>();
            var paymentMap = payments
                .Where(p => !string.IsNullOrWhiteSpace(p.TransactionId))
                .GroupBy(p => p.TransactionId.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.ToList(), StringComparer.OrdinalIgnoreCase);

            // Cross-portal sync: read Vendor Portal OTP statuses & Vendor-initiated purchases from this Middleman
            var (mmProfile, _, mmMobiles) = await ResolveMiddlemanIdentityAsync(effectiveId);
            var vpOtpMap = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                if (saleIds.Count > 0 || mmMobiles.Count > 0)
                {
                    var saleIdSet = new HashSet<string>(saleIds, StringComparer.OrdinalIgnoreCase);
                    var vpOtps = await _context.VpOtpConfirmations.AsNoTracking()
                        .Where(o => o.PartyCategory == "Middleman")
                        .Select(o => new { o.TransactionCode, o.Mobile, o.OtpStatus })
                        .ToListAsync();
                    foreach (var o in vpOtps)
                    {
                        if (saleIdSet.Contains(o.TransactionCode.Trim()) || mmMobiles.Contains(NormalizeMobile(o.Mobile)))
                        {
                            vpOtpMap[o.TransactionCode.Trim()] = o.OtpStatus;
                        }
                    }
                }
            }
            catch { }

            var allItems = new List<MiddlemanVendorSaleDto>();
            var seenCodes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var s in rawSales)
            {
                var codeKey = s.SaleId.Trim();
                seenCodes.Add(codeKey);
                var dto = MapSaleToDto(s);

                if (vpOtpMap.TryGetValue(codeKey, out var vpOtpStatus))
                {
                    if (string.Equals(vpOtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(vpOtpStatus, "Verified", StringComparison.OrdinalIgnoreCase))
                    {
                        dto.OtpStatus = "Confirmed";
                        dto.Status = "Completed";
                    }
                    else if (string.Equals(vpOtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                    {
                        dto.OtpStatus = "Rejected";
                        dto.Status = "Cancelled";
                    }
                }

                if (ledgerMap.TryGetValue(codeKey, out var led))
                {
                    dto.PaidAmount = led.SettledAmount;
                    dto.OutstandingAmount = Math.Max(0, dto.TotalAmount - led.SettledAmount);
                    dto.PaymentStatus = dto.OutstandingAmount <= 0 && dto.TotalAmount > 0
                        ? "Paid"
                        : (dto.PaidAmount > 0 ? "Partially Paid" : "Unpaid");
                }
                else
                {
                    dto.PaidAmount = 0;
                    dto.OutstandingAmount = dto.TotalAmount;
                    dto.PaymentStatus = dto.TotalAmount > 0 ? "Unpaid" : "Paid";
                }

                if (string.Equals(dto.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dto.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dto.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dto.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase))
                {
                    dto.OutstandingAmount = 0;
                    dto.PaymentStatus = "Cancelled";
                }

                if (paymentMap.TryGetValue(codeKey, out var pmts))
                {
                    dto.PaymentHistory = pmts.Select(MapPaymentToDto).ToList();
                }

                allItems.Add(dto);
            }

            // Include Vendor Portal-initiated purchases from this Middleman (reusing preloaded vpOtpMap)
            var vendorPortalSales = await ReadVendorPortalPurchasesForMiddlemanAsync(effectiveId, mmMobiles, vpOtpMap, mmProfile?.MiddlemanPortalId);
            foreach (var vs in vendorPortalSales)
            {
                if (seenCodes.Add(vs.SaleId.Trim()))
                {
                    allItems.Add(vs);
                }
            }

            IEnumerable<MiddlemanVendorSaleDto> filtered = allItems;

            // Filter: Status (supports both normalized business states Pending/Accepted/Rejected and legacy statuses)
            if (!string.IsNullOrWhiteSpace(query.Status) && !string.Equals(query.Status, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var st = query.Status.Trim().ToLower();
                if (st == "pending")
                {
                    filtered = filtered.Where(x =>
                        string.Equals(x.Status, "Pending", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.Status, "Pending Confirmation", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Pending", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Pending OTP", StringComparison.OrdinalIgnoreCase));
                }
                else if (st == "accepted" || st == "confirmed" || st == "completed")
                {
                    filtered = filtered.Where(x => IsConfirmedVendorOrder(x.Status, x.OtpStatus));
                }
                else if (st == "rejected" || st == "cancelled")
                {
                    filtered = filtered.Where(x =>
                        string.Equals(x.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase));
                }
                else
                {
                    filtered = filtered.Where(x => x.Status.ToLower() == st || x.OtpStatus.ToLower() == st);
                }
            }

            // Filter: Date range
            if (query.StartDate.HasValue)
            {
                var start = query.StartDate.Value.Date;
                filtered = filtered.Where(x => x.SalesDate.Date >= start);
            }
            if (query.EndDate.HasValue)
            {
                var end = query.EndDate.Value.Date;
                filtered = filtered.Where(x => x.SalesDate.Date <= end);
            }

            // Filter: CropName
            if (!string.IsNullOrWhiteSpace(query.CropName) && !string.Equals(query.CropName, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var cn = query.CropName.Trim().ToLower();
                filtered = filtered.Where(x => x.CropName.ToLower().Contains(cn));
            }

            // Search Filter
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                var s = query.Search.Trim().ToLower();
                filtered = filtered.Where(x =>
                    x.SaleId.ToLower().Contains(s) ||
                    x.VendorId.ToLower().Contains(s) ||
                    (x.BusinessName != null && x.BusinessName.ToLower().Contains(s)) ||
                    x.CropName.ToLower().Contains(s) ||
                    (x.Mobile != null && x.Mobile.Contains(s)));
            }

            var ordered = filtered
                .OrderByDescending(x => x.SalesDate)
                .ThenByDescending(x => x.Id)
                .ToList();

            var totalItems = ordered.Count;
            var page = query.Page <= 0 ? 1 : query.Page;
            var pageSize = query.PageSize <= 0 ? 1000 : query.PageSize;
            var pageItems = ordered.Skip((page - 1) * pageSize).Take(pageSize).ToList();

            return new MiddlemanVendorSalePageDto
            {
                Items = pageItems,
                TotalItems = totalItems,
                Page = page,
                PageSize = pageSize,
            };
        }

        public async Task<MiddlemanVendorSaleDto?> GetVendorSaleByIdAsync(long middlemanId, string saleId)
        {
            var effectiveId = middlemanId;
            var sale = await _context.MiddlemanVendorSales
                .AsNoTracking()
                .FirstOrDefaultAsync(x =>
                    x.MiddlemanId == effectiveId &&
                    (x.SaleId == saleId || x.Id.ToString() == saleId));

            if (sale == null)
            {
                var all = await GetVendorSalesAsync(effectiveId, new MiddlemanVendorSaleQueryDto { Page = 1, PageSize = 1000 });
                return all.Items.FirstOrDefault(x =>
                    string.Equals(x.SaleId, saleId, StringComparison.OrdinalIgnoreCase) ||
                    x.Id.ToString() == saleId);
            }

            var dto = MapSaleToDto(sale);
            var led = await _context.MiddlemanLedgers.AsNoTracking()
                .FirstOrDefaultAsync(l => l.TransactionId == sale.SaleId);
            if (led != null)
            {
                dto.PaidAmount = led.SettledAmount;
                dto.OutstandingAmount = Math.Max(0, dto.TotalAmount - led.SettledAmount);
                dto.PaymentStatus = dto.OutstandingAmount <= 0 && dto.TotalAmount > 0
                    ? "Paid"
                    : (dto.PaidAmount > 0 ? "Partially Paid" : "Unpaid");
            }
            else
            {
                dto.PaidAmount = 0;
                dto.OutstandingAmount = dto.TotalAmount;
                dto.PaymentStatus = dto.TotalAmount > 0 ? "Unpaid" : "Paid";
            }

            if (string.Equals(dto.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(dto.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(dto.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(dto.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase))
            {
                dto.OutstandingAmount = 0;
                dto.PaymentStatus = "Cancelled";
            }

            var pmts = await _context.MiddlemanPayments.AsNoTracking()
                .Where(p => p.TransactionId == sale.SaleId)
                .OrderBy(p => p.PaymentDate)
                .ToListAsync();
            dto.PaymentHistory = pmts.Select(MapPaymentToDto).ToList();

            return dto;
        }

        public async Task<MiddlemanVendorSaleDto> CreateVendorSaleAsync(long middlemanId, CreateMiddlemanVendorSaleRequest request)
        {
            if (!request.IsDraft)
            {
                var availableStock = await _inventoryService.GetAvailableStockForSaleAsync(
                    middlemanId, request.CropName, request.Variety, request.Unit);
                if (request.Quantity > availableStock)
                {
                    throw new InvalidOperationException(
                        $"Insufficient available stock for {request.CropName}. Available quantity: {availableStock}.");
                }
            }

            // Lookup Vendor Info from both offline MiddlemanVendors and Portal Vendors
            var vendor = await _context.MiddlemanVendors
                .FirstOrDefaultAsync(x => x.VendorId == request.VendorId || x.Id.ToString() == request.VendorId);

            var (portalVendorId, portalUser, portalVendor, portalProfile) =
                await ResolvePortalVendorAsync(request.VendorId, vendor?.Mobile);

            var vendorCode = vendor?.VendorId
                ?? portalVendor?.VendorCode
                ?? portalProfile?.VendorCode
                ?? request.VendorId;
            var vendorName = vendor?.BusinessName
                ?? portalProfile?.BusinessName
                ?? portalUser?.FullName
                ?? request.BusinessName
                ?? request.VendorName
                ?? "Registered Buyer";
            var ownerName = vendor?.OwnerName ?? portalProfile?.OwnerName ?? portalUser?.FullName;
            var mobile = vendor?.Mobile ?? portalProfile?.Mobile ?? portalUser?.Mobile;

            // Generate unique Sale Code (SAL-XXXX)
            var nextNum = 7816;
            var lastSale = await _context.MiddlemanVendorSales
                .OrderByDescending(x => x.Id)
                .FirstOrDefaultAsync();

            if (lastSale != null && lastSale.SaleId.StartsWith("SAL-"))
            {
                if (int.TryParse(lastSale.SaleId.Substring(4), out var num))
                {
                    nextNum = Math.Max(nextNum, num + 1);
                }
            }

            var saleCode = $"SAL-{nextNum:D4}";
            while (await _context.MiddlemanVendorSales.AnyAsync(x => x.SaleId == saleCode) ||
                   await _context.VpOtpConfirmations.AnyAsync(x => x.TransactionCode == saleCode))
            {
                nextNum++;
                saleCode = $"SAL-{nextNum:D4}";
            }

            var subtotal = Math.Round(request.Quantity * request.Rate, 2);
            var totalAmount = subtotal + request.TransportationCharges + request.OtherCharges;

            var isDraft = request.IsDraft;

            var entity = new MiddlemanVendorSale
            {
                MiddlemanId = middlemanId,
                SaleId = saleCode,
                VendorId = vendorCode,
                VendorName = vendorName,
                OwnerName = ownerName,
                Mobile = mobile,
                BusinessName = vendorName,
                CropName = request.CropName.Trim(),
                Variety = !string.IsNullOrWhiteSpace(request.Variety) ? request.Variety.Trim() : "Standard",
                QualityGrade = !string.IsNullOrWhiteSpace(request.QualityGrade) ? request.QualityGrade.Trim() : "Grade A",
                Quantity = request.Quantity,
                Unit = !string.IsNullOrWhiteSpace(request.Unit) ? request.Unit.Trim() : "Quintal",
                Rate = request.Rate,
                Subtotal = subtotal,
                TransportationCharges = request.TransportationCharges,
                OtherCharges = request.OtherCharges,
                TotalAmount = totalAmount,
                SalesDate = request.SalesDate ?? DateTime.UtcNow,
                ExpectedDeliveryDate = request.ExpectedDeliveryDate,
                ExpectedPaymentDate = request.ExpectedPaymentDate,
                DeliveryLocation = request.DeliveryLocation,
                OtpStatus = isDraft ? "Draft" : "Pending OTP",
                Status = isDraft ? "Draft" : "Pending Confirmation",
                Notes = request.Notes,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow,
            };

            _context.MiddlemanVendorSales.Add(entity);

            if (!isDraft)
            {
                await FinalizeVendorSaleSideEffectsAsync(
                    middlemanId, entity, vendor, portalVendorId, portalVendor?.UserId ?? portalUser?.Id, isNewSale: true);
            }
            else
            {
                await _context.SaveChangesAsync();
            }

            return MapSaleToDto(entity);
        }

        public async Task<MiddlemanVendorSaleDto?> UpdateVendorSaleAsync(long middlemanId, string saleId, CreateMiddlemanVendorSaleRequest request)
        {
            var existing = await _context.MiddlemanVendorSales
                .FirstOrDefaultAsync(x => x.MiddlemanId == middlemanId &&
                                          (x.SaleId == saleId || x.Id.ToString() == saleId));
            if (existing == null) return null;

            if (!request.IsDraft)
            {
                var availableStock = await _inventoryService.GetAvailableStockForSaleAsync(
                    middlemanId, request.CropName, request.Variety, request.Unit);
                if (request.Quantity > availableStock)
                {
                    throw new InvalidOperationException(
                        $"Insufficient available stock for {request.CropName}. Available quantity: {availableStock}.");
                }
            }

            var vendor = await _context.MiddlemanVendors
                .FirstOrDefaultAsync(x => x.VendorId == request.VendorId || x.Id.ToString() == request.VendorId);

            var (portalVendorId, portalUser, portalVendor, portalProfile) =
                await ResolvePortalVendorAsync(request.VendorId, vendor?.Mobile);

            var vendorCode = vendor?.VendorId
                ?? portalVendor?.VendorCode
                ?? portalProfile?.VendorCode
                ?? request.VendorId;
            var vendorName = vendor?.BusinessName
                ?? portalProfile?.BusinessName
                ?? portalUser?.FullName
                ?? request.BusinessName
                ?? request.VendorName
                ?? "Registered Buyer";
            var ownerName = vendor?.OwnerName ?? portalProfile?.OwnerName ?? portalUser?.FullName;
            var mobile = vendor?.Mobile ?? portalProfile?.Mobile ?? portalUser?.Mobile;

            var subtotal = Math.Round(request.Quantity * request.Rate, 2);
            var totalAmount = subtotal + request.TransportationCharges + request.OtherCharges;
            var isDraft = request.IsDraft;
            var status = isDraft ? "Draft" : "Pending Confirmation";
            var otpStatus = isDraft ? "Draft" : "Pending OTP";

            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_UpdateDraftVendorSale",
                ("p_middleman_id", middlemanId),
                ("p_sale_id", saleId),
                ("p_vendor_id", vendorCode ?? string.Empty),
                ("p_vendor_name", vendorName ?? "Registered Buyer"),
                ("p_owner_name", string.IsNullOrWhiteSpace(ownerName) ? DBNull.Value : ownerName),
                ("p_mobile", string.IsNullOrWhiteSpace(mobile) ? DBNull.Value : mobile),
                ("p_business_name", string.IsNullOrWhiteSpace(vendorName) ? DBNull.Value : vendorName),
                ("p_crop_name", request.CropName?.Trim() ?? string.Empty),
                ("p_variety", !string.IsNullOrWhiteSpace(request.Variety) ? request.Variety.Trim() : "Standard"),
                ("p_quality_grade", !string.IsNullOrWhiteSpace(request.QualityGrade) ? request.QualityGrade.Trim() : "Grade A"),
                ("p_quantity", request.Quantity),
                ("p_unit", !string.IsNullOrWhiteSpace(request.Unit) ? request.Unit.Trim() : "Quintal"),
                ("p_rate", request.Rate),
                ("p_subtotal", subtotal),
                ("p_transport", request.TransportationCharges),
                ("p_other", request.OtherCharges),
                ("p_total", totalAmount),
                ("p_sales_date", request.SalesDate ?? existing.SalesDate),
                ("p_expected_delivery_date", request.ExpectedDeliveryDate),
                ("p_expected_payment_date", request.ExpectedPaymentDate),
                ("p_delivery_location", string.IsNullOrWhiteSpace(request.DeliveryLocation) ? DBNull.Value : request.DeliveryLocation),
                ("p_status", status),
                ("p_otp_status", otpStatus),
                ("p_notes", string.IsNullOrWhiteSpace(request.Notes) ? DBNull.Value : request.Notes));

            await _context.Entry(existing).ReloadAsync();

            if (!isDraft)
            {
                await FinalizeVendorSaleSideEffectsAsync(
                    middlemanId, existing, vendor, portalVendorId, portalVendor?.UserId ?? portalUser?.Id);
            }

            return MapSaleToDto(existing);
        }

        public async Task<bool> DeleteVendorSaleAsync(long middlemanId, string saleId)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteDraftVendorSale",
                ("p_middleman_id", middlemanId),
                ("p_sale_id", saleId?.Trim() ?? string.Empty));
            return true;
        }

        private async Task FinalizeVendorSaleSideEffectsAsync(
            long middlemanId,
            MiddlemanVendorSale entity,
            MiddlemanVendor? vendor,
            long portalVendorId,
            long? portalVendorUserId = null,
            bool isNewSale = false)
        {
            if (vendor != null)
            {
                vendor.TotalPurchases += 1;
                vendor.TotalPurchaseValue += entity.TotalAmount;
                vendor.OutstandingReceivables += entity.TotalAmount;
                vendor.UpdatedAt = DateTime.UtcNow;
            }

            var ledgerCode = $"LED-{DateTime.UtcNow:yyyyMMdd}-{Random.Shared.Next(1000, 9999)}";
            var ledgerEntry = new MiddlemanLedger
            {
                MiddlemanId = entity.MiddlemanId,
                LedgerCode = ledgerCode,
                Date = entity.SalesDate,
                TransactionId = entity.SaleId,
                Category = "Vendor Sale",
                Description = $"Sale: {entity.Quantity} {entity.Unit} of {entity.CropName} to {entity.BusinessName ?? entity.VendorName}",
                PartyId = entity.VendorId,
                PartyName = entity.BusinessName ?? entity.VendorName,
                PartyCategory = "Vendor",
                Debit = entity.TotalAmount,
                Credit = 0m,
                ProcessingExpenses = entity.TransportationCharges + entity.OtherCharges,
                ExpectedPaymentDate = entity.ExpectedPaymentDate,
                Status = "Unpaid",
                SettledAmount = 0m,
                OutstandingAmount = entity.TotalAmount,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };
            _context.MiddlemanLedgers.Add(ledgerEntry);
            await _context.SaveChangesAsync();

            var confCode = $"CONF-V-{entity.Id:D4}";
            var otpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp();
            var expiryDate = DateTime.UtcNow.AddHours(48);
            AgriPurchaseBilling.Application.Security.OtpSecurityHelper.CacheIssuedOtp(
                otpCode,
                expiryDate,
                entity.SaleId,
                confCode);
            var conf = new MiddlemanConfirmation
            {
                MiddlemanId = entity.MiddlemanId,
                ConfirmationCode = confCode,
                TransactionId = entity.SaleId,
                TransactionType = "Vendor Sale",
                PartyType = "Vendor",
                PartyId = entity.VendorId,
                PartyName = entity.BusinessName ?? entity.VendorName,
                PartyMobile = entity.Mobile,
                Crop = entity.CropName,
                Variety = string.IsNullOrWhiteSpace(entity.Variety) ? "Standard" : entity.Variety,
                Quantity = entity.Quantity,
                Unit = string.IsNullOrWhiteSpace(entity.Unit) ? "Quintal" : entity.Unit,
                PricePerUnit = entity.Rate,
                TransactionAmount = entity.TotalAmount,
                OtpStatus = "Pending",
                OtpCode = otpCode,
                RequestDate = DateTime.UtcNow,
                ExpiryDate = expiryDate,
                Notes = entity.Notes,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };
            _context.MiddlemanConfirmations.Add(conf);
            await _context.SaveChangesAsync();

            var (mmProf, mmUsr, _) = await ResolveMiddlemanIdentityAsync(middlemanId);

            if (portalVendorId > 0)
            {
                try
                {
                    await SyncVendorSaleToVendorPortalAsync(
                        middlemanId,
                        portalVendorId,
                        entity,
                        confCode,
                        otpCode,
                        expiryDate,
                        mmProf,
                        mmUsr,
                        skipOtpDuplicateCheck: isNewSale);
                }
                catch { }
            }

            try
            {
                var mmName = mmProf?.RegisteredBusinessName ?? mmProf?.OwnerName ?? mmUsr?.FullName ?? "Registered Middleman";
                var mmCode = mmProf?.MiddlemanPortalId ?? $"MID-{middlemanId:D4}";
                var mmMob = mmProf?.Mobile ?? mmUsr?.Mobile ?? string.Empty;

                long? vendorUserId = portalVendorUserId ?? (portalVendorId > 0
                    ? await _context.Vendors.AsNoTracking()
                        .Where(v => v.Id == portalVendorId)
                        .Select(v => (long?)v.UserId)
                        .FirstOrDefaultAsync()
                    : null);

                await _context.Database.ExecuteSqlRawAsync(
                    "CALL sp_VM_UpsertCentralizedTransaction({0}, {1}, {2}, {3}, {4}, {5}, {6}, {7}, {8}, {9}, {10}, {11}, {12}, {13}, {14}, {15}, {16}, {17}, {18}, {19}, {20}, {21}, {22}, {23}, {24}, {25}, {26}, {27}, {28});",
                    new object[]
                    {
                        entity.SaleId,
                        "MiddlemanSale",
                        entity.SaleId,
                        "Middleman",
                        middlemanId,
                        middlemanId,
                        mmName,
                        mmCode,
                        mmMob,
                        "Vendor",
                        vendorUserId.HasValue ? (object)vendorUserId.Value : DBNull.Value,
                        portalVendorId > 0 ? (object)portalVendorId : DBNull.Value,
                        entity.BusinessName ?? entity.VendorName,
                        entity.VendorId,
                        entity.Mobile ?? string.Empty,
                        entity.CropName,
                        string.IsNullOrWhiteSpace(entity.Variety) ? "Standard" : entity.Variety,
                        entity.Quantity,
                        string.IsNullOrWhiteSpace(entity.Unit) ? "Quintal" : entity.Unit,
                        entity.Rate,
                        entity.TotalAmount,
                        0m,
                        entity.TotalAmount,
                        "Pending",
                        "Pending",
                        "Pending",
                        string.Empty,
                        entity.SalesDate,
                        DBNull.Value
                    });
            }
            catch { }
        }

        private async Task EnsureSeedDataAsync(long middlemanId)
        {
            if (await _context.MiddlemanVendors.AnyAsync()) return;

            var seedList = new List<MiddlemanVendor>
            {
                new MiddlemanVendor
                {
                    MiddlemanId = middlemanId,
                    VendorId = "VEN-0001",
                    BusinessName = "Kaveri Modern Rice Millers Ltd",
                    OwnerName = "V. Raghava Rao",
                    Mobile = "9848112233",
                    Email = "purchases@kaveririce.com",
                    BusinessType = "Processing Unit",
                    GstNumber = "37AAACK1234F1Z1",
                    Address = "Industrial Development Area, Autonagar, Guntur",
                    District = "Guntur",
                    State = "Andhra Pradesh",
                    PinCode = "522001",
                    TotalPurchases = 8,
                    TotalPurchaseValue = 2450000,
                    OutstandingReceivables = 320000,
                    Status = "Active",
                    Notes = "Major buyer of Paddy BPT 5204 & MTU 1010 varieties."
                },
                new MiddlemanVendor
                {
                    MiddlemanId = middlemanId,
                    VendorId = "VEN-0002",
                    BusinessName = "Annapurna Spices & Exports Corp",
                    OwnerName = "K. Subba Rao",
                    Mobile = "9849223344",
                    Email = "info@annapurnaspices.in",
                    BusinessType = "Wholesaler",
                    GstNumber = "37AABCA5678B1Z2",
                    Address = "Chilli Market Yard Gate 2, Guntur",
                    District = "Guntur",
                    State = "Andhra Pradesh",
                    PinCode = "522004",
                    TotalPurchases = 6,
                    TotalPurchaseValue = 3180000,
                    OutstandingReceivables = 450000,
                    Status = "Active",
                    Notes = "Export-grade dry red chilli wholesaler."
                },
                new MiddlemanVendor
                {
                    MiddlemanId = middlemanId,
                    VendorId = "VEN-0003",
                    BusinessName = "Godavari Feeds & Agro Commodities",
                    OwnerName = "N. Prasad Reddy",
                    Mobile = "9440334455",
                    Email = "supply@godavarifeeds.com",
                    BusinessType = "Distributor",
                    GstNumber = "36AAECG9012D1Z3",
                    Address = "Plot 18, NH-65 Bypass, Suryapet",
                    District = "Suryapet",
                    State = "Telangana",
                    PinCode = "508213",
                    TotalPurchases = 5,
                    TotalPurchaseValue = 1220000,
                    OutstandingReceivables = 110000,
                    Status = "Active",
                    Notes = "Buys yellow maize and broken grain in bulk."
                },
                new MiddlemanVendor
                {
                    MiddlemanId = middlemanId,
                    VendorId = "VEN-0004",
                    BusinessName = "Deccan Cotton Ginning & Pressing Mills",
                    OwnerName = "B. Jagadish Kumar",
                    Mobile = "9885114422",
                    Email = "deccan.ginning@gmail.com",
                    BusinessType = "Processing Unit",
                    GstNumber = "36AAGCD3456C1Z4",
                    Address = "Station Road, Warangal",
                    District = "Warangal",
                    State = "Telangana",
                    PinCode = "506002",
                    TotalPurchases = 4,
                    TotalPurchaseValue = 2650000,
                    OutstandingReceivables = 280000,
                    Status = "Active",
                    Notes = "Procures raw seed cotton (Kapas) directly."
                },
                new MiddlemanVendor
                {
                    MiddlemanId = middlemanId,
                    VendorId = "VEN-0005",
                    BusinessName = "Sri Venkateswara Grain Traders",
                    OwnerName = "Ch. Venkata Ramana",
                    Mobile = "9652009988",
                    Email = "sv.grain.traders@outlook.com",
                    BusinessType = "Trader",
                    GstNumber = "37AABCS7890E1Z6",
                    Address = "Main Bazar, Tadepalligudem",
                    District = "West Godavari",
                    State = "Andhra Pradesh",
                    PinCode = "534101",
                    TotalPurchases = 3,
                    TotalPurchaseValue = 840000,
                    OutstandingReceivables = 0,
                    Status = "Active",
                    Notes = "Deals in coarse and fine grain cereals."
                }
            };

            await _context.MiddlemanVendors.AddRangeAsync(seedList);
            await _context.SaveChangesAsync();
        }

        private static MiddlemanVendorDto MapToDto(MiddlemanVendor x)
        {
            return new MiddlemanVendorDto
            {
                Id = x.Id,
                MiddlemanId = x.MiddlemanId,
                VendorId = x.VendorId,
                BusinessName = x.BusinessName,
                OwnerName = x.OwnerName,
                Mobile = x.Mobile,
                Email = x.Email,
                BusinessType = x.BusinessType,
                GstNumber = x.GstNumber,
                Address = x.Address,
                District = x.District,
                State = x.State,
                PinCode = x.PinCode,
                TotalPurchases = x.TotalPurchases,
                TotalPurchaseValue = x.TotalPurchaseValue,
                OutstandingReceivables = x.OutstandingReceivables,
                Status = x.Status,
                Notes = x.Notes,
                SourcePortal = "Middleman Offline",
                CreatedAt = x.CreatedAt,
                UpdatedAt = x.UpdatedAt,
            };
        }

        private static MiddlemanPaymentDto MapPaymentToDto(MiddlemanPayment p)
        {
            return new MiddlemanPaymentDto
            {
                Id = p.Id,
                PaymentCode = p.PaymentCode,
                LedgerId = p.LedgerId,
                TransactionId = p.TransactionId,
                PartyCategory = p.PartyCategory,
                PartyId = p.PartyId,
                PartyName = p.PartyName,
                PaymentDirection = p.PaymentDirection,
                OriginalAmount = p.OriginalAmount,
                PaymentAmount = p.PaymentAmount,
                TotalPaidAfter = p.TotalPaidAfter,
                BalanceAfter = p.BalanceAfter,
                PaymentMode = p.PaymentMode,
                ReferenceNo = p.ReferenceNo,
                Status = p.Status,
                Notes = p.Notes,
                PaymentDate = p.PaymentDate.ToString("yyyy-MM-dd HH:mm")
            };
        }

        private static MiddlemanVendorSaleDto MapSaleToDto(MiddlemanVendorSale x)
        {
            return new MiddlemanVendorSaleDto
            {
                Id = x.Id,
                MiddlemanId = x.MiddlemanId,
                SaleId = x.SaleId,
                VendorId = x.VendorId,
                VendorName = x.VendorName,
                OwnerName = x.OwnerName,
                Mobile = x.Mobile,
                BusinessName = x.BusinessName,
                CropName = x.CropName,
                Variety = x.Variety,
                QualityGrade = x.QualityGrade,
                Quantity = x.Quantity,
                Unit = x.Unit,
                Rate = x.Rate,
                Subtotal = x.Subtotal,
                TransportationCharges = x.TransportationCharges,
                OtherCharges = x.OtherCharges,
                TotalAmount = x.TotalAmount,
                SalesDate = x.SalesDate,
                ExpectedDeliveryDate = x.ExpectedDeliveryDate,
                ExpectedPaymentDate = x.ExpectedPaymentDate,
                DeliveryLocation = x.DeliveryLocation,
                OtpStatus = x.OtpStatus,
                ConfirmationDate = x.ConfirmationDate,
                Status = x.Status,
                OrderSource = string.IsNullOrWhiteSpace(x.OrderSource) ? "Middleman Portal" : x.OrderSource,
                RejectionReason = x.RejectionReason,
                DecisionAt = x.DecisionAt,
                DecisionByUserId = x.DecisionByUserId,
                AllocatedStockId = x.AllocatedStockId,
                Cogs = x.Cogs,
                Notes = x.Notes,
                CreatedAt = x.CreatedAt,
                UpdatedAt = x.UpdatedAt,
            };
        }
    }
}
