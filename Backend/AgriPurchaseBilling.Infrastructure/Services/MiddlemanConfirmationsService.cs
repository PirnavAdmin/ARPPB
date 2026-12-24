using System;
using System.Collections.Generic;
using System.Data;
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
    public class MiddlemanConfirmationsService : IMiddlemanConfirmationsService
    {
        private readonly AppDbContext _context;

        public MiddlemanConfirmationsService(AppDbContext context)
        {
            _context = context;
        }

        private static string? ResolveAccessibleOtpCode(string? storedCodeOrHash, string? transactionCode, string? confirmationCode, long vpOtpId = 0)
        {
            var cached = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.TryGetIssuedOtp(
                vpOtpId > 0 ? vpOtpId.ToString() : null,
                transactionCode,
                confirmationCode);
            if (!string.IsNullOrWhiteSpace(cached))
            {
                return cached;
            }

            if (!string.IsNullOrWhiteSpace(storedCodeOrHash) && !storedCodeOrHash.Contains(':'))
            {
                return storedCodeOrHash.Trim();
            }

            return null;
        }

        private async Task EnsureSeedDataAsync(long middlemanId)
        {
            try
            {
                if (await _context.MiddlemanConfirmations.AnyAsync()) return;

                var initialData = new List<MiddlemanConfirmation>
                {
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-F001",
                        TransactionId = "PUR-0005",
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = "FAR-0006",
                        PartyName = "P. Narsimha Reddy",
                        PartyMobile = "9885412980",
                        Crop = "Chilli",
                        Variety = "Armoor",
                        Quantity = 80m,
                        Unit = "Quintal",
                        PricePerUnit = 18200m,
                        TransactionAmount = 1466000m,
                        OtpStatus = "Pending",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 11, 2, 10, 15, 0),
                        ExpiryDate = new DateTime(2026, 11, 6, 18, 0, 0),
                        ConfirmationDate = null,
                        Notes = "80 Quintals Armoor Chilli. Pending farmer OTP submission."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-F002",
                        TransactionId = "PUR-0001",
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = "FAR-0001",
                        PartyName = "M. Chenna Reddy",
                        PartyMobile = "9849123450",
                        Crop = "Chilli",
                        Variety = "Teja (S17)",
                        Quantity = 120m,
                        Unit = "Quintal",
                        PricePerUnit = 19500m,
                        TransactionAmount = 2354000m,
                        OtpStatus = "Confirmed",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 10, 12, 14, 10, 0),
                        ExpiryDate = new DateTime(2026, 10, 14, 18, 0, 0),
                        ConfirmationDate = new DateTime(2026, 10, 12, 14, 35, 0),
                        Notes = "Verified and stock added to STK-0001."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-F003",
                        TransactionId = "PUR-0004",
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = "FAR-0004",
                        PartyName = "K. Tirupathi Rao",
                        PartyMobile = "9701238901",
                        Crop = "Cotton",
                        Variety = "Bunny Bt",
                        Quantity = 90m,
                        Unit = "Quintal",
                        PricePerUnit = 7400m,
                        TransactionAmount = 678000m,
                        OtpStatus = "Confirmed",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 10, 28, 17, 15, 0),
                        ExpiryDate = new DateTime(2026, 10, 30, 18, 0, 0),
                        ConfirmationDate = new DateTime(2026, 10, 28, 17, 45, 0),
                        Notes = "Confirmed by farmer. Stored in Ginning Yard."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-F004",
                        TransactionId = "PUR-EX01",
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = "FAR-0002",
                        PartyName = "B. Srinivasulu",
                        PartyMobile = "9440187654",
                        Crop = "Maize",
                        Variety = "DHM 117",
                        Quantity = 40m,
                        Unit = "Quintal",
                        PricePerUnit = 2100m,
                        TransactionAmount = 87000m,
                        OtpStatus = "Expired",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 10, 1, 9, 30, 0),
                        ExpiryDate = new DateTime(2026, 10, 3, 18, 0, 0),
                        ConfirmationDate = null,
                        Notes = "Farmer was unable to verify within 48-hour window."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-V001",
                        TransactionId = "SAL-0005",
                        TransactionType = "Vendor Sale",
                        PartyType = "Vendor",
                        PartyId = "VEN-0001",
                        PartyName = "Kaveri Modern Rice Millers Ltd",
                        PartyMobile = "9848112233",
                        Crop = "Paddy",
                        Variety = "BPT 5204 (Samba Mahsuri)",
                        Quantity = 50m,
                        Unit = "Quintal",
                        PricePerUnit = 2800m,
                        TransactionAmount = 145000m,
                        OtpStatus = "Pending",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 11, 4, 14, 0, 0),
                        ExpiryDate = new DateTime(2026, 11, 7, 18, 0, 0),
                        ConfirmationDate = null,
                        Notes = "50 Quintals BPT 5204. Awaiting procurement manager OTP."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-V002",
                        TransactionId = "SAL-0001",
                        TransactionType = "Vendor Sale",
                        PartyType = "Vendor",
                        PartyId = "VEN-0002",
                        PartyName = "Annapurna Spices & Exports Corp",
                        PartyMobile = "9849223344",
                        Crop = "Chilli",
                        Variety = "Teja (S17)",
                        Quantity = 60m,
                        Unit = "Quintal",
                        PricePerUnit = 22800m,
                        TransactionAmount = 1383000m,
                        OtpStatus = "Confirmed",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 10, 16, 15, 50, 0),
                        ExpiryDate = new DateTime(2026, 10, 18, 18, 0, 0),
                        ConfirmationDate = new DateTime(2026, 10, 16, 16, 20, 0),
                        Notes = "Vendor confirmed dispatch receipt."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-V003",
                        TransactionId = "SAL-REJ01",
                        TransactionType = "Vendor Sale",
                        PartyType = "Vendor",
                        PartyId = "VEN-0003",
                        PartyName = "Godavari Feeds & Agro Commodities",
                        PartyMobile = "9440334455",
                        Crop = "Wheat",
                        Variety = "Lokwan",
                        Quantity = 30m,
                        Unit = "Quintal",
                        PricePerUnit = 3000m,
                        TransactionAmount = 94000m,
                        OtpStatus = "Rejected",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 10, 8, 11, 0, 0),
                        ExpiryDate = new DateTime(2026, 10, 10, 18, 0, 0),
                        ConfirmationDate = new DateTime(2026, 10, 8, 16, 30, 0),
                        Notes = "Price adjustment requested due to moisture level. Transaction re-drafted."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-C001",
                        TransactionId = "CUS-SAL-0004",
                        TransactionType = "Customer Sale",
                        PartyType = "Customer",
                        PartyId = "CUS-0003",
                        PartyName = "Sai Ram Cattle & Poultry Feeds",
                        PartyMobile = "9989778899",
                        Crop = "Maize",
                        Variety = "Kaveri 50",
                        Quantity = 20m,
                        Unit = "Quintal",
                        PricePerUnit = 2450m,
                        TransactionAmount = 50500m,
                        OtpStatus = "Pending",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 11, 3, 16, 20, 0),
                        ExpiryDate = new DateTime(2026, 11, 6, 18, 0, 0),
                        ConfirmationDate = null,
                        Notes = "Pending customer OTP verification on delivery."
                    },
                    new MiddlemanConfirmation
                    {
                        MiddlemanId = middlemanId,
                        ConfirmationCode = "CONF-C002",
                        TransactionId = "CUS-SAL-0001",
                        TransactionType = "Customer Sale",
                        PartyType = "Customer",
                        PartyId = "CUS-0001",
                        PartyName = "Raju Kirana & Agro Stores",
                        PartyMobile = "9849556677",
                        Crop = "Chilli",
                        Variety = "Teja (S17)",
                        Quantity = 15m,
                        Unit = "Quintal",
                        PricePerUnit = 23500m,
                        TransactionAmount = 356000m,
                        OtpStatus = "Confirmed",
                        OtpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp(),
                        RequestDate = new DateTime(2026, 10, 20, 13, 10, 0),
                        ExpiryDate = new DateTime(2026, 10, 22, 18, 0, 0),
                        ConfirmationDate = new DateTime(2026, 10, 20, 13, 40, 0),
                        Notes = "Verified by shop owner."
                    }
                };

                await _context.MiddlemanConfirmations.AddRangeAsync(initialData);
                await _context.SaveChangesAsync();
            }
            catch
            {
                // Non-blocking if table not yet created or migration pending
            }
        }

        private static string NormalizeMobile(string? mobile)
        {
            if (string.IsNullOrWhiteSpace(mobile)) return string.Empty;
            var digits = new string(mobile.Where(char.IsDigit).ToArray());
            return digits.Length > 10 ? digits[^10..] : digits;
        }

        private async Task<HashSet<string>> ResolveMiddlemanMobilesAsync(long middlemanId)
        {
            var mobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var profileMobile = await _context.MiddlemanProfiles.AsNoTracking()
                .Where(p => p.UserId == middlemanId || p.Id == middlemanId)
                .Select(p => p.Mobile)
                .FirstOrDefaultAsync();
            var normProfile = NormalizeMobile(profileMobile);
            if (!string.IsNullOrEmpty(normProfile)) mobiles.Add(normProfile);

            var userMobile = await _context.Users.AsNoTracking()
                .Where(u => u.Id == middlemanId)
                .Select(u => u.Mobile)
                .FirstOrDefaultAsync();
            var normUser = NormalizeMobile(userMobile);
            if (!string.IsNullOrEmpty(normUser)) mobiles.Add(normUser);

            return mobiles;
        }

        private async Task<List<MiddlemanConfirmationDto>> BuildMergedConfirmationsAsync(long middlemanId)
        {
            var mmConfirmations = new List<MiddlemanConfirmation>();
            var mmMobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var rawPortalSales = new List<(string SaleCode, string? BuyerMobile)>();
            var rawPortalOrders = new List<(long Id, long FarmerId, string SaleCode, string? BuyerMobile, string CropName, string CropVariety, decimal SellingQuantity, string Unit, decimal PricePerUnit, decimal TotalAmount, string? OtpStatus, string? OtpCode, DateTime CreatedAt, DateTime? OtpExpiresAt, DateTime? ConfirmedAt, string? Notes)>();
            var rawVpOtps = new List<(long Id, long VendorId, string? ConfirmationCode, string TransactionCode, string PartyCategory, string? Mobile, string? Product, decimal Quantity, string? Unit, decimal Amount, string OtpStatus, string? OtpHash, DateTime SentAt, DateTime? ExpiresAt, DateTime? ConfirmedAt)>();

            // Execute all 5 read-only cross-portal queries in a single multi-result-set WAN round-trip
            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync();
            try
            {
                await using (var cmd = conn.CreateCommand())
                {
                    cmd.Transaction = _context.Database.CurrentTransaction?.GetDbTransaction();
                    cmd.CommandText = @"
                        SELECT id, middleman_id, confirmation_code, transaction_id, transaction_type,
                               party_type, party_id, party_name, party_mobile, crop, variety,
                               quantity, unit, price_per_unit, transaction_amount, otp_status,
                               otp_code, request_date, expiry_date, confirmation_date, notes,
                               created_at, updated_at
                        FROM middleman_confirmations
                        WHERE middleman_id = @mid
                        ORDER BY id DESC;

                        SELECT Mobile FROM MiddlemanProfiles WHERE UserId = @mid OR Id = @mid;

                        SELECT Mobile FROM Users WHERE Id = @mid;

                        SELECT sale_code, buyer_mobile
                        FROM farmer_my_sales
                        WHERE is_active = 1 AND buyer_category = 'Middleman';

                        SELECT id, farmer_id, sale_code, buyer_mobile, crop_name, crop_variety,
                               selling_quantity, unit, price_per_unit, total_amount, otp_status,
                               otp_code, created_at, otp_expires_at, confirmed_at, notes
                        FROM farmer_sell_products
                        WHERE is_active = 1 AND buyer_category = 'Middleman';

                        SELECT id, vendor_id, confirmation_code, transaction_code, party_category,
                               mobile, product, quantity, unit, amount, otp_status, otp_hash,
                               sent_at, expires_at, confirmed_at
                        FROM vp_otp_confirmations
                        WHERE party_category = 'Middleman'
                           OR transaction_code COLLATE utf8mb4_unicode_ci IN (SELECT transaction_id COLLATE utf8mb4_unicode_ci FROM middleman_confirmations WHERE middleman_id = @mid);";
                    var pMid = cmd.CreateParameter();
                    pMid.ParameterName = "@mid";
                    pMid.Value = middlemanId;
                    cmd.Parameters.Add(pMid);

                    await using var r = await cmd.ExecuteReaderAsync();

                    // RS 1: middleman_confirmations
                    while (await r.ReadAsync())
                    {
                        mmConfirmations.Add(new MiddlemanConfirmation
                        {
                            Id = r.GetInt64(0),
                            MiddlemanId = r.GetInt64(1),
                            ConfirmationCode = r.IsDBNull(2) ? string.Empty : r.GetString(2),
                            TransactionId = r.IsDBNull(3) ? string.Empty : r.GetString(3),
                            TransactionType = r.IsDBNull(4) ? string.Empty : r.GetString(4),
                            PartyType = r.IsDBNull(5) ? string.Empty : r.GetString(5),
                            PartyId = r.IsDBNull(6) ? string.Empty : r.GetString(6),
                            PartyName = r.IsDBNull(7) ? string.Empty : r.GetString(7),
                            PartyMobile = r.IsDBNull(8) ? null : r.GetString(8),
                            Crop = r.IsDBNull(9) ? string.Empty : r.GetString(9),
                            Variety = r.IsDBNull(10) ? "Standard" : r.GetString(10),
                            Quantity = r.IsDBNull(11) ? 0m : r.GetDecimal(11),
                            Unit = r.IsDBNull(12) ? "Quintal" : r.GetString(12),
                            PricePerUnit = r.IsDBNull(13) ? 0m : r.GetDecimal(13),
                            TransactionAmount = r.IsDBNull(14) ? 0m : r.GetDecimal(14),
                            OtpStatus = r.IsDBNull(15) ? "Pending" : r.GetString(15),
                            OtpCode = r.IsDBNull(16) ? null : r.GetString(16),
                            RequestDate = r.IsDBNull(17) ? DateTime.UtcNow : r.GetDateTime(17),
                            ExpiryDate = r.IsDBNull(18) ? null : r.GetDateTime(18),
                            ConfirmationDate = r.IsDBNull(19) ? null : r.GetDateTime(19),
                            Notes = r.IsDBNull(20) ? null : r.GetString(20),
                            CreatedAt = r.IsDBNull(21) ? DateTime.UtcNow : r.GetDateTime(21),
                            UpdatedAt = r.IsDBNull(22) ? DateTime.UtcNow : r.GetDateTime(22),
                        });
                    }

                    // RS 2a: middleman mobiles from MiddlemanProfiles
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var norm = NormalizeMobile(r.IsDBNull(0) ? null : r.GetString(0));
                            if (!string.IsNullOrEmpty(norm)) mmMobiles.Add(norm);
                        }
                    }

                    // RS 2b: middleman mobiles from Users
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var norm = NormalizeMobile(r.IsDBNull(0) ? null : r.GetString(0));
                            if (!string.IsNullOrEmpty(norm)) mmMobiles.Add(norm);
                        }
                    }

                    // RS 3: farmer_my_sales
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            rawPortalSales.Add((
                                r.IsDBNull(0) ? string.Empty : r.GetString(0),
                                r.IsDBNull(1) ? null : r.GetString(1)));
                        }
                    }

                    // RS 4: farmer_sell_products
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            rawPortalOrders.Add((
                                r.GetInt64(0),
                                r.GetInt64(1),
                                r.IsDBNull(2) ? string.Empty : r.GetString(2),
                                r.IsDBNull(3) ? null : r.GetString(3),
                                r.IsDBNull(4) ? string.Empty : r.GetString(4),
                                r.IsDBNull(5) ? "Standard" : r.GetString(5),
                                r.IsDBNull(6) ? 0m : r.GetDecimal(6),
                                r.IsDBNull(7) ? "Quintal" : r.GetString(7),
                                r.IsDBNull(8) ? 0m : r.GetDecimal(8),
                                r.IsDBNull(9) ? 0m : r.GetDecimal(9),
                                r.IsDBNull(10) ? null : r.GetString(10),
                                r.IsDBNull(11) ? null : r.GetString(11),
                                r.IsDBNull(12) ? DateTime.UtcNow : r.GetDateTime(12),
                                r.IsDBNull(13) ? null : r.GetDateTime(13),
                                r.IsDBNull(14) ? null : r.GetDateTime(14),
                                r.IsDBNull(15) ? null : r.GetString(15)));
                        }
                    }

                    // RS 5: vp_otp_confirmations
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            rawVpOtps.Add((
                                r.GetInt64(0),
                                r.GetInt64(1),
                                r.IsDBNull(2) ? null : r.GetString(2),
                                r.IsDBNull(3) ? string.Empty : r.GetString(3),
                                r.IsDBNull(4) ? string.Empty : r.GetString(4),
                                r.IsDBNull(5) ? null : r.GetString(5),
                                r.IsDBNull(6) ? null : r.GetString(6),
                                r.IsDBNull(7) ? 0m : r.GetDecimal(7),
                                r.IsDBNull(8) ? null : r.GetString(8),
                                r.IsDBNull(9) ? 0m : r.GetDecimal(9),
                                r.IsDBNull(10) ? "Pending" : r.GetString(10),
                                r.IsDBNull(11) ? null : r.GetString(11),
                                r.IsDBNull(12) ? DateTime.UtcNow : r.GetDateTime(12),
                                r.IsDBNull(13) ? null : r.GetDateTime(13),
                                r.IsDBNull(14) ? null : r.GetDateTime(14)));
                        }
                    }
                }

                var mmTxnCodes = mmConfirmations
                    .Where(x => !string.IsNullOrWhiteSpace(x.TransactionId))
                    .Select(x => x.TransactionId.Trim())
                    .ToHashSet(StringComparer.OrdinalIgnoreCase);

                var farmerConfirmedCodes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                var farmerSellByCode = new Dictionary<string, (long Id, long FarmerId, string SaleCode, string CropName, string CropVariety, decimal SellingQuantity, string Unit, decimal PricePerUnit, decimal TotalAmount, string? OtpStatus, string? OtpCode, DateTime CreatedAt, DateTime? OtpExpiresAt, DateTime? ConfirmedAt, string? Notes)>(StringComparer.OrdinalIgnoreCase);
                var farmerMap = new Dictionary<long, (string? FarmerCode, string? FarmName, string? Mobile, string? FullName, string? UserMobile)>();

                if (mmTxnCodes.Count > 0 || mmMobiles.Count > 0)
                {
                    foreach (var s in rawPortalSales)
                    {
                        var trimmedCode = s.SaleCode.Trim();
                        if (mmTxnCodes.Contains(trimmedCode) || mmMobiles.Contains(NormalizeMobile(s.BuyerMobile)))
                        {
                            farmerConfirmedCodes.Add(trimmedCode);
                        }
                    }

                    foreach (var s in rawPortalOrders)
                    {
                        var trimmedCode = s.SaleCode.Trim();
                        if (mmTxnCodes.Contains(trimmedCode) || mmMobiles.Contains(NormalizeMobile(s.BuyerMobile)))
                        {
                            farmerSellByCode[trimmedCode] = (
                                s.Id, s.FarmerId, s.SaleCode, s.CropName, s.CropVariety,
                                s.SellingQuantity, s.Unit, s.PricePerUnit, s.TotalAmount,
                                s.OtpStatus, s.OtpCode, s.CreatedAt, s.OtpExpiresAt, s.ConfirmedAt, s.Notes);
                        }
                    }

                    var neededFarmerIds = farmerSellByCode.Values
                        .Where(v => !mmTxnCodes.Contains(v.SaleCode.Trim()))
                        .Select(x => x.FarmerId)
                        .Distinct()
                        .ToList();
                    if (neededFarmerIds.Count > 0)
                    {
                        var fRows = await _context.Farmers
                            .AsNoTracking()
                            .Where(f => neededFarmerIds.Contains(f.Id))
                            .Select(f => new
                            {
                                f.Id,
                                f.FarmerCode,
                                f.FarmName,
                                f.Mobile,
                                FullName = f.User != null ? f.User.FullName : null,
                                UserMobile = f.User != null ? f.User.Mobile : null,
                            })
                            .ToListAsync();
                        foreach (var f in fRows)
                        {
                            farmerMap[f.Id] = (f.FarmerCode, f.FarmName, f.Mobile, f.FullName, f.UserMobile);
                        }
                    }
                }

                var merged = new List<MiddlemanConfirmationDto>(mmConfirmations.Count + farmerSellByCode.Count);
                var seenTxns = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

                foreach (var x in mmConfirmations)
                {
                    var dto = MapToDto(x);
                    var codeKey = (x.TransactionId ?? string.Empty).Trim();
                    if (!string.IsNullOrEmpty(codeKey))
                    {
                        seenTxns.Add(codeKey);
                        if (farmerSellByCode.TryGetValue(codeKey, out var fs) &&
                            (string.Equals(fs.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(fs.OtpStatus, "Not Required", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(fs.OtpStatus, "Bypassed", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(fs.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(fs.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase)))
                        {
                            dto.OtpStatus = fs.OtpStatus!;
                        }
                        else if (farmerConfirmedCodes.Contains(codeKey) &&
                                 (string.IsNullOrWhiteSpace(dto.OtpStatus) ||
                                  string.Equals(dto.OtpStatus, "Pending", StringComparison.OrdinalIgnoreCase)))
                        {
                            dto.OtpStatus = "Confirmed";
                        }
                    }
                    merged.Add(dto);
                }

                if (rawVpOtps.Count > 0 && (mmTxnCodes.Count > 0 || mmMobiles.Count > 0))
                {
                    var vpOtpByCode = rawVpOtps
                        .GroupBy(o => o.TransactionCode.Trim(), StringComparer.OrdinalIgnoreCase)
                        .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

                    foreach (var dto in merged)
                    {
                        var codeKey = (dto.TransactionId ?? string.Empty).Trim();
                        if (!string.IsNullOrEmpty(codeKey) && vpOtpByCode.TryGetValue(codeKey, out var vo))
                        {
                            if (string.Equals(vo.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                                string.Equals(vo.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase))
                            {
                                dto.OtpStatus = "Verified";
                            }
                            else if (string.Equals(vo.OtpStatus, "Not Required", StringComparison.OrdinalIgnoreCase) ||
                                     string.Equals(vo.OtpStatus, "Bypassed", StringComparison.OrdinalIgnoreCase) ||
                                     string.Equals(vo.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                                     string.Equals(vo.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                            {
                                dto.OtpStatus = vo.OtpStatus;
                            }
                        }
                    }

                    var vendorInitiated = rawVpOtps.Where(o =>
                        string.Equals(o.PartyCategory, "Middleman", StringComparison.OrdinalIgnoreCase) &&
                        mmMobiles.Contains(NormalizeMobile(o.Mobile)) &&
                        !seenTxns.Contains(o.TransactionCode.Trim())).ToList();

                    if (vendorInitiated.Count > 0)
                    {
                        var vIds = vendorInitiated.Select(o => o.VendorId).Distinct().ToList();
                        var vProfiles = (await _context.VendorProfiles.AsNoTracking()
                            .Where(p => p.VendorId.HasValue && vIds.Contains(p.VendorId.Value))
                            .Select(p => new { p.VendorId, p.VendorCode, p.BusinessName, p.Mobile })
                            .ToListAsync())
                            .GroupBy(p => p.VendorId!.Value)
                            .ToDictionary(g => g.Key, g => g.First());

                        foreach (var vo in vendorInitiated)
                        {
                            var code = vo.TransactionCode.Trim();
                            if (!seenTxns.Add(code)) continue;
                            vProfiles.TryGetValue(vo.VendorId, out var vp);
                            merged.Add(new MiddlemanConfirmationDto
                            {
                                Id = vo.Id,
                                MiddlemanId = middlemanId,
                                ConfirmationCode = vo.ConfirmationCode ?? $"CONF-VP-{vo.Id:D4}",
                                TransactionId = code,
                                TransactionType = "Vendor Sale",
                                PartyType = "Vendor",
                                PartyId = vp?.VendorCode ?? $"VEN-{vo.VendorId:D4}",
                                PartyName = vp?.BusinessName ?? "Portal Vendor",
                                PartyMobile = vp?.Mobile,
                                Crop = vo.Product ?? "Agricultural Produce",
                                Variety = "Standard",
                                Quantity = vo.Quantity,
                                Unit = vo.Unit ?? "Quintal",
                                PricePerUnit = vo.Quantity > 0 ? Math.Round(vo.Amount / vo.Quantity, 2) : vo.Amount,
                                TransactionAmount = vo.Amount,
                                OtpStatus = vo.OtpStatus,
                                OtpCode = ResolveAccessibleOtpCode(null, code, vo.ConfirmationCode ?? $"CONF-VP-{vo.Id:D4}", vo.Id),
                                RequestDate = vo.SentAt.ToString("yyyy-MM-dd HH:mm"),
                                ExpiryDate = vo.ExpiresAt?.ToString("yyyy-MM-dd HH:mm"),
                                ConfirmationDate = vo.ConfirmedAt?.ToString("yyyy-MM-dd HH:mm"),
                                Notes = "Synced from Vendor Portal"
                            });
                        }
                    }
                }

                foreach (var (code, s) in farmerSellByCode)
                {
                    if (!seenTxns.Add(code)) continue;
                    farmerMap.TryGetValue(s.FarmerId, out var fm);
                    var otpStatus = !string.IsNullOrWhiteSpace(s.OtpStatus) &&
                                    !string.Equals(s.OtpStatus, "Pending", StringComparison.OrdinalIgnoreCase)
                        ? s.OtpStatus
                        : (farmerConfirmedCodes.Contains(code) ? "Verified" : "Pending");

                    merged.Add(new MiddlemanConfirmationDto
                    {
                        Id = s.Id,
                        MiddlemanId = middlemanId,
                        ConfirmationCode = $"CONF-FP-{s.Id:D4}",
                        TransactionId = s.SaleCode,
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = fm.FarmerCode ?? $"FAR-{s.FarmerId:D4}",
                        PartyName = fm.FullName ?? fm.FarmName ?? "Portal Farmer",
                        PartyMobile = fm.Mobile ?? fm.UserMobile,
                        Crop = s.CropName,
                        Variety = s.CropVariety,
                        Quantity = s.SellingQuantity,
                        Unit = s.Unit,
                        PricePerUnit = s.PricePerUnit,
                        TransactionAmount = s.TotalAmount,
                        OtpStatus = otpStatus,
                        OtpCode = ResolveAccessibleOtpCode(s.OtpCode, s.SaleCode, $"CONF-FP-{s.Id:D4}"),
                        RequestDate = s.CreatedAt.ToString("yyyy-MM-dd HH:mm"),
                        ExpiryDate = s.OtpExpiresAt?.ToString("yyyy-MM-dd HH:mm"),
                        ConfirmationDate = s.ConfirmedAt?.ToString("yyyy-MM-dd HH:mm"),
                        Notes = s.Notes
                    });
                }

                return merged;
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }
        }

        private async Task SyncFarmerPortalOnVerifyAsync(string txnId, MiddlemanPurchase? purchase)
        {
            if (string.IsNullOrWhiteSpace(txnId)) return;
            var now = DateTime.UtcNow;

            var sellOrder = await _context.FarmerSellProducts
                .FirstOrDefaultAsync(s => s.SaleCode == txnId || s.SaleCode.ToLower() == txnId.ToLower());

            if (sellOrder == null) return;

            sellOrder.OtpStatus = "Confirmed";
            sellOrder.Status = "Confirmed";
            sellOrder.ConfirmedAt = now;
            sellOrder.UpdatedAt = now;

            bool saleExists = await _context.FarmerMySales
                .AsNoTracking()
                .AnyAsync(m => m.SaleCode == sellOrder.SaleCode);

            if (!saleExists)
            {
                var mySale = new FarmerMySale
                {
                    SellProductId = sellOrder.Id,
                    SaleCode = sellOrder.SaleCode,
                    FarmerId = sellOrder.FarmerId,
                    CropId = sellOrder.CropId,
                    CropName = sellOrder.CropName,
                    CropVariety = sellOrder.CropVariety,
                    QualityGrade = sellOrder.QualityGrade,
                    BuyerCategory = string.IsNullOrWhiteSpace(sellOrder.BuyerCategory) ? "Middleman" : sellOrder.BuyerCategory,
                    BuyerName = sellOrder.BuyerName,
                    BuyerMobile = sellOrder.BuyerMobile,
                    QuantityDispatched = sellOrder.SellingQuantity,
                    Unit = sellOrder.Unit,
                    SellingRate = sellOrder.PricePerUnit,
                    TotalRevenue = sellOrder.TotalAmount,
                    Status = "Confirmed",
                    PaymentStatus = "Pending",
                    DeliveryStatus = "Scheduled",
                    PickupLocation = sellOrder.PickupLocation,
                    ExpectedPaymentDate = purchase?.ExpectedPaymentDate ?? now.AddDays(7),
                    ConfirmedAt = now,
                    Notes = sellOrder.Notes,
                    IsActive = true,
                    CreatedAt = now,
                    UpdatedAt = now
                };
                _context.FarmerMySales.Add(mySale);
            }
        }

        private async Task SyncVendorAndCustomerOtpAsync(string txnId, bool isVendor, bool isCustomer, string newStatus, string? reason = null, string? newOtpCode = null, DateTime? newExpiry = null, long? decisionByUserId = null)
        {
            if (string.IsNullOrWhiteSpace(txnId)) return;
            var now = DateTime.UtcNow;

            // 1. Update vp_otp_confirmations (shared by Vendor Portal & Customer Portal)
            bool isVerifyStatus = string.Equals(newStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(newStatus, "Verified", StringComparison.OrdinalIgnoreCase);
            bool isRejectStatus = string.Equals(newStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(newStatus, "Cancelled", StringComparison.OrdinalIgnoreCase);

            var vpOtp = await _context.VpOtpConfirmations
                .FirstOrDefaultAsync(o => o.TransactionCode == txnId || o.TransactionCode.ToLower() == txnId.ToLower());
            if (vpOtp != null)
            {
                vpOtp.OtpStatus = isVerifyStatus ? "Verified" : (isRejectStatus ? "Cancelled" : newStatus);
                if (isVerifyStatus)
                    vpOtp.ConfirmedAt = now;
                if (!string.IsNullOrWhiteSpace(newOtpCode))
                    vpOtp.OtpHash = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.HashSaltedSha256Otp(newOtpCode);
                if (newExpiry.HasValue)
                    vpOtp.ExpiresAt = newExpiry.Value;
                vpOtp.UpdatedAt = now;
            }

            // 2. For Customer Sales, update vp_sales order & OTP status
            if (isCustomer)
            {
                var vpSale = await _context.VpSales
                    .FirstOrDefaultAsync(s => s.SaleCode == txnId || s.OrderCode == txnId || s.SaleCode.ToLower() == txnId.ToLower());
                if (vpSale != null)
                {
                    vpSale.OtpStatus = isVerifyStatus ? "Verified" : (isRejectStatus ? "Cancelled" : newStatus);
                    if (isVerifyStatus)
                    {
                        vpSale.OrderStatus = "Processing";
                    }
                    else if (isRejectStatus)
                    {
                        vpSale.OrderStatus = "Cancelled";
                        vpSale.PaymentStatus = "Cancelled";
                        vpSale.CancelReason = reason ?? "Declined by party";
                    }
                    else if (string.Equals(newStatus, "Pending", StringComparison.OrdinalIgnoreCase))
                    {
                        vpSale.OrderStatus = "Pending";
                    }
                    vpSale.UpdatedAt = now;
                }
            }

            // 3. For Vendor Sales, synchronize incoming Vendor Purchase via stored procedure (stock, ledger, centralized txn) when applicable
            if (isVendor)
            {
                if (decisionByUserId.HasValue && decisionByUserId.Value > 0 &&
                    (isVerifyStatus || isRejectStatus))
                {
                    if (isVerifyStatus && vpOtp != null)
                    {
                        await _context.SaveChangesAsync();
                    }
                    var handledBySp = await TrySyncIncomingVendorPurchaseViaSpAsync(
                        decisionByUserId.Value,
                        txnId,
                        isVerifyStatus,
                        reason);
                    if (handledBySp) return;
                }

                var conn = _context.Database.GetDbConnection();
                bool openedHere = conn.State != ConnectionState.Open;
                if (openedHere) await conn.OpenAsync();
                try
                {
                    await using (var cmd = conn.CreateCommand())
                    {
                        cmd.Transaction = _context.Database.CurrentTransaction?.GetDbTransaction();
                        string logStatus = isVerifyStatus ? "Verified" : (isRejectStatus ? "Cancelled" : newStatus);
                        cmd.CommandText = @"
                            UPDATE vendor_middleman_otp_logs
                            SET Status = @st,
                                VerifiedAt = CASE WHEN @st = 'Verified' THEN @now ELSE VerifiedAt END,
                                OtpCode = COALESCE(@otp, OtpCode)
                            WHERE ActionDetails LIKE CONCAT('%', @txn, '%');";
                        var p1 = cmd.CreateParameter(); p1.ParameterName = "@st"; p1.Value = logStatus; cmd.Parameters.Add(p1);
                        var p2 = cmd.CreateParameter(); p2.ParameterName = "@now"; p2.Value = now; cmd.Parameters.Add(p2);
                        var p3 = cmd.CreateParameter(); p3.ParameterName = "@otp"; p3.Value = (object?)newOtpCode ?? DBNull.Value; cmd.Parameters.Add(p3);
                        var p4 = cmd.CreateParameter(); p4.ParameterName = "@txn"; p4.Value = txnId; cmd.Parameters.Add(p4);
                        await cmd.ExecuteNonQueryAsync();
                    }

                    if (isVerifyStatus || isRejectStatus)
                    {
                        await using var vmpCmd = conn.CreateCommand();
                        vmpCmd.Transaction = _context.Database.CurrentTransaction?.GetDbTransaction();
                        string vmpStatus = isVerifyStatus ? "Accepted" : "Rejected";
                        vmpCmd.CommandText = @"
                            UPDATE vendor_middleman_purchases
                            SET OrderStatus = @ost,
                                PaymentStatus = CASE WHEN @ost = 'Rejected' THEN 'Cancelled' ELSE PaymentStatus END,
                                DueAmount = CASE WHEN @ost = 'Rejected' THEN 0.00 ELSE DueAmount END,
                                RejectionReason = CASE WHEN @ost = 'Rejected' THEN @reason ELSE NULL END,
                                DecisionAt = @now,
                                DecisionByUserId = COALESCE(@uid, DecisionByUserId)
                            WHERE PurchaseCode = @txn;";
                        var o1 = vmpCmd.CreateParameter(); o1.ParameterName = "@ost"; o1.Value = vmpStatus; vmpCmd.Parameters.Add(o1);
                        var o2 = vmpCmd.CreateParameter(); o2.ParameterName = "@reason"; o2.Value = (object?)(reason ?? "Declined by party"); vmpCmd.Parameters.Add(o2);
                        var o3 = vmpCmd.CreateParameter(); o3.ParameterName = "@now"; o3.Value = now; vmpCmd.Parameters.Add(o3);
                        var o4 = vmpCmd.CreateParameter(); o4.ParameterName = "@uid"; o4.Value = (object?)decisionByUserId ?? DBNull.Value; vmpCmd.Parameters.Add(o4);
                        var o5 = vmpCmd.CreateParameter(); o5.ParameterName = "@txn"; o5.Value = txnId; vmpCmd.Parameters.Add(o5);
                        await vmpCmd.ExecuteNonQueryAsync();
                    }
                }
                finally
                {
                    if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
                }
            }
        }

        private async Task<bool> TrySyncIncomingVendorPurchaseViaSpAsync(long middlemanUserId, string txnId, bool isAccept, string? reason)
        {
            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync();
            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = isAccept ? "sp_MiddlemanAcceptIncomingVendorOrder" : "sp_MiddlemanRejectIncomingVendorOrder";
                cmd.CommandType = CommandType.StoredProcedure;

                var pMid = cmd.CreateParameter();
                pMid.ParameterName = "p_middleman_user_id";
                pMid.Value = middlemanUserId;
                cmd.Parameters.Add(pMid);

                var pId = cmd.CreateParameter();
                pId.ParameterName = "p_order_identifier";
                pId.Value = txnId;
                cmd.Parameters.Add(pId);

                if (!isAccept)
                {
                    var pReason = cmd.CreateParameter();
                    pReason.ParameterName = "p_rejection_reason";
                    pReason.Value = string.IsNullOrWhiteSpace(reason) ? "Declined by middleman" : reason.Trim();
                    cmd.Parameters.Add(pReason);
                }

                await cmd.ExecuteNonQueryAsync();
                return true;
            }
            catch (MySqlConnector.MySqlException ex) when (ex.SqlState == "45000")
            {
                if (ex.Message.StartsWith("404|", StringComparison.Ordinal))
                {
                    return false;
                }
                var sep = ex.Message.IndexOf('|');
                if (sep > 0 && int.TryParse(ex.Message[..sep], out int statusCode))
                {
                    throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(
                        statusCode, ex.Message[(sep + 1)..]);
                }
                throw new InvalidOperationException(ex.Message, ex);
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }
        }

        private async Task CallFarmerOrderRejectSpAsync(long farmerId, string orderIdentifier, string? reason)
        {
            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync();
            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_FarmerOrderReject";
                cmd.CommandType = CommandType.StoredProcedure;

                var p1 = cmd.CreateParameter(); p1.ParameterName = "p_farmer_id"; p1.Value = farmerId; cmd.Parameters.Add(p1);
                var p2 = cmd.CreateParameter(); p2.ParameterName = "p_order_identifier"; p2.Value = orderIdentifier; cmd.Parameters.Add(p2);
                var p3 = cmd.CreateParameter(); p3.ParameterName = "p_reason"; p3.Value = string.IsNullOrWhiteSpace(reason) ? "Declined by middleman" : reason.Trim(); cmd.Parameters.Add(p3);
                var p4 = cmd.CreateParameter(); p4.ParameterName = "p_target_status"; p4.Value = "Rejected"; cmd.Parameters.Add(p4);
                await cmd.ExecuteNonQueryAsync();
            }
            catch (MySqlConnector.MySqlException ex) when (ex.SqlState == "45000")
            {
                var sep = ex.Message.IndexOf('|');
                if (sep > 0 && int.TryParse(ex.Message[..sep], out int statusCode))
                {
                    throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(
                        statusCode, ex.Message[(sep + 1)..]);
                }
                throw new InvalidOperationException(ex.Message, ex);
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }
        }

        private static MiddlemanOtpSummaryDto BuildSummaryFromList(List<MiddlemanConfirmationDto> list) => new()
        {
            TotalRequests = list.Count,
            PendingCount = list.Count(x => string.Equals(x.OtpStatus, "Pending", StringComparison.OrdinalIgnoreCase)),
            VerifiedCount = list.Count(x => string.Equals(x.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) || string.Equals(x.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase)),
            FailedOrExpiredCount = list.Count(x => string.Equals(x.OtpStatus, "Failed", StringComparison.OrdinalIgnoreCase) || string.Equals(x.OtpStatus, "Expired", StringComparison.OrdinalIgnoreCase) || string.Equals(x.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase)),
            FarmerCount = list.Count(x => string.Equals(x.PartyType, "Farmer", StringComparison.OrdinalIgnoreCase)),
            VendorCount = list.Count(x => string.Equals(x.PartyType, "Vendor", StringComparison.OrdinalIgnoreCase)),
            CustomerCount = list.Count(x => string.Equals(x.PartyType, "Customer", StringComparison.OrdinalIgnoreCase)),
            AllCount = list.Count
        };

        private static MiddlemanOtpPageDto BuildPageFromList(List<MiddlemanConfirmationDto> list, MiddlemanOtpQueryDto query)
        {
            IEnumerable<MiddlemanConfirmationDto> queryable = list;

            // Filter: Category / PartyType
            if (!string.IsNullOrWhiteSpace(query.Category) && !string.Equals(query.Category, "All", StringComparison.OrdinalIgnoreCase))
            {
                var c = query.Category.Trim().ToLower();
                queryable = queryable.Where(x => x.PartyType.ToLower() == c);
            }

            // Filter: OTP Status
            if (!string.IsNullOrWhiteSpace(query.OtpStatus) && !string.Equals(query.OtpStatus, "All", StringComparison.OrdinalIgnoreCase))
            {
                var s = query.OtpStatus.Trim().ToLower();
                queryable = queryable.Where(x => x.OtpStatus.ToLower() == s);
            }

            // Filter: Search
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                var search = query.Search.Trim().ToLower();
                queryable = queryable.Where(x =>
                    x.ConfirmationCode.ToLower().Contains(search) ||
                    x.TransactionId.ToLower().Contains(search) ||
                    x.PartyName.ToLower().Contains(search) ||
                    x.PartyId.ToLower().Contains(search) ||
                    (x.PartyMobile != null && x.PartyMobile.Contains(search)) ||
                    x.Crop.ToLower().Contains(search));
            }

            var filteredList = queryable.ToList();
            var totalCount = filteredList.Count;
            var page = query.Page <= 0 ? 1 : query.Page;
            var pageSize = query.PageSize <= 0 ? 1000 : query.PageSize;

            var items = filteredList
                .Skip((page - 1) * pageSize)
                .Take(pageSize)
                .ToList();

            return new MiddlemanOtpPageDto
            {
                Items = items,
                TotalCount = totalCount,
                Page = page,
                PageSize = pageSize
            };
        }

        public async Task<(MiddlemanOtpSummaryDto Summary, MiddlemanOtpPageDto Page)> GetConfirmationsWithSummaryAsync(long middlemanId, MiddlemanOtpQueryDto query)
        {
            var list = await BuildMergedConfirmationsAsync(middlemanId);
            return (BuildSummaryFromList(list), BuildPageFromList(list, query));
        }

        public async Task<MiddlemanConfirmationDto?> GetConfirmationByIdAsync(long middlemanId, string id)
        {
            var cleanId = id?.Trim() ?? string.Empty;
            if (string.IsNullOrWhiteSpace(cleanId)) return null;

            var entity = await FindMiddlemanConfirmationAsync(middlemanId, cleanId);
            if (entity != null)
            {
                return MapToDto(entity);
            }

            var sellOrder = await FindFarmerPortalSellProductQuery(cleanId)
                .AsNoTracking()
                .FirstOrDefaultAsync();
            if (sellOrder != null)
            {
                var fm = await _context.Farmers.AsNoTracking()
                    .Where(f => f.Id == sellOrder.FarmerId)
                    .Select(f => new { f.FarmerCode, f.FarmName, f.Mobile, FullName = f.User != null ? f.User.FullName : null, UserMobile = f.User != null ? f.User.Mobile : null })
                    .FirstOrDefaultAsync();
                return new MiddlemanConfirmationDto
                {
                    Id = sellOrder.Id,
                    MiddlemanId = middlemanId,
                    ConfirmationCode = $"CONF-FP-{sellOrder.Id:D4}",
                    TransactionId = sellOrder.SaleCode,
                    TransactionType = "Farmer Purchase",
                    PartyType = "Farmer",
                    PartyId = fm?.FarmerCode ?? $"FAR-{sellOrder.FarmerId:D4}",
                    PartyName = fm?.FullName ?? fm?.FarmName ?? "Portal Farmer",
                    PartyMobile = fm?.Mobile ?? fm?.UserMobile,
                    Crop = sellOrder.CropName,
                    Variety = sellOrder.CropVariety,
                    Quantity = sellOrder.SellingQuantity,
                    Unit = sellOrder.Unit,
                    PricePerUnit = sellOrder.PricePerUnit,
                    TransactionAmount = sellOrder.TotalAmount,
                    OtpStatus = string.IsNullOrWhiteSpace(sellOrder.OtpStatus) ? "Pending" : sellOrder.OtpStatus,
                    OtpCode = ResolveAccessibleOtpCode(sellOrder.OtpCode, sellOrder.SaleCode, $"CONF-FP-{sellOrder.Id:D4}"),
                    RequestDate = sellOrder.CreatedAt.ToString("yyyy-MM-dd HH:mm"),
                    ExpiryDate = sellOrder.OtpExpiresAt?.ToString("yyyy-MM-dd HH:mm"),
                    ConfirmationDate = sellOrder.ConfirmedAt?.ToString("yyyy-MM-dd HH:mm"),
                    Notes = sellOrder.Notes
                };
            }

            var vpOtp = await FindVendorInitiatedOtpAsync(middlemanId, cleanId);
            if (vpOtp != null)
            {
                return await MapVendorOtpToDtoAsync(middlemanId, vpOtp);
            }

            return null;
        }

        private async Task<MiddlemanConfirmation?> FindMiddlemanConfirmationAsync(long middlemanId, string cleanId)
        {
            if (string.IsNullOrWhiteSpace(cleanId)) return null;

            var lower = cleanId.ToLower();

            // Farmer-portal synthetic codes (CONF-FP-xxxx) belong to farmer_sell_products, not middleman_confirmations.
            if (lower.StartsWith("conf-fp-")) return null;

            bool isNumeric = long.TryParse(cleanId, out var numericId);

            // 1. Scoped to this middleman by exact ConfirmationCode, TransactionId, or numeric Id
            var entity = await _context.MiddlemanConfirmations
                .FirstOrDefaultAsync(x =>
                    x.MiddlemanId == middlemanId &&
                    (x.ConfirmationCode.ToLower() == lower ||
                     x.TransactionId.ToLower() == lower ||
                     (isNumeric && x.Id == numericId)));

            if (entity != null) return entity;

            // 2. Fallback across middlemen ONLY by exact ConfirmationCode or TransactionId (never raw numeric Id)
            if (!isNumeric)
            {
                entity = await _context.MiddlemanConfirmations
                    .FirstOrDefaultAsync(x =>
                        x.ConfirmationCode.ToLower() == lower ||
                        x.TransactionId.ToLower() == lower);
            }

            return entity;
        }

        private IQueryable<FarmerSellProduct> FindFarmerPortalSellProductQuery(string cleanId)
        {
            var lower = cleanId.ToLower();
            var hasNumericId = long.TryParse(cleanId, out var numericId);
            if (!hasNumericId &&
                lower.StartsWith("conf-fp-", StringComparison.Ordinal) &&
                long.TryParse(cleanId.AsSpan("CONF-FP-".Length), out var syntheticId))
            {
                numericId = syntheticId;
                hasNumericId = true;
            }

            return _context.FarmerSellProducts.Where(s =>
                s.IsActive &&
                s.BuyerCategory == "Middleman" &&
                (s.SaleCode.ToLower() == lower ||
                 (hasNumericId && s.Id == numericId)));
        }

        private async Task<VpOtpConfirmation?> FindVendorInitiatedOtpAsync(long middlemanId, string cleanId)
        {
            if (string.IsNullOrWhiteSpace(cleanId)) return null;

            var lower = cleanId.ToLower();
            bool isNumeric = long.TryParse(cleanId, out var numericId);
            var mmMobiles = await ResolveMiddlemanMobilesAsync(middlemanId);

            var candidates = await _context.VpOtpConfirmations
                .Where(o => o.PartyCategory == "Middleman")
                .ToListAsync();

            var scoped = candidates.Where(o => mmMobiles.Contains(NormalizeMobile(o.Mobile))).ToList();
            var match = scoped.FirstOrDefault(o =>
                string.Equals(o.ConfirmationCode, cleanId, StringComparison.OrdinalIgnoreCase) ||
                string.Equals(o.TransactionCode, cleanId, StringComparison.OrdinalIgnoreCase) ||
                string.Equals($"CONF-VP-{o.Id:D4}", cleanId, StringComparison.OrdinalIgnoreCase) ||
                (isNumeric && o.Id == numericId));

            if (match != null) return match;

            if (!isNumeric)
            {
                return candidates.FirstOrDefault(o =>
                    string.Equals(o.ConfirmationCode, cleanId, StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(o.TransactionCode, cleanId, StringComparison.OrdinalIgnoreCase) ||
                    string.Equals($"CONF-VP-{o.Id:D4}", cleanId, StringComparison.OrdinalIgnoreCase));
            }

            return null;
        }

        private async Task<MiddlemanConfirmationDto> MapVendorOtpToDtoAsync(long middlemanId, VpOtpConfirmation vo, string? issuedPlainOtp = null)
        {
            var vp = await _context.VendorProfiles.AsNoTracking()
                .FirstOrDefaultAsync(p => p.VendorId == vo.VendorId);
            var confCode = vo.ConfirmationCode ?? $"CONF-VP-{vo.Id:D4}";
            var resolvedOtp = !string.IsNullOrWhiteSpace(issuedPlainOtp)
                ? issuedPlainOtp.Trim()
                : ResolveAccessibleOtpCode(null, vo.TransactionCode, confCode, vo.Id);

            return new MiddlemanConfirmationDto
            {
                Id = vo.Id,
                MiddlemanId = middlemanId,
                ConfirmationCode = confCode,
                TransactionId = vo.TransactionCode.Trim(),
                TransactionType = "Vendor Sale",
                PartyType = "Vendor",
                PartyId = vp?.VendorCode ?? $"VEN-{vo.VendorId:D4}",
                PartyName = vp?.BusinessName ?? "Portal Vendor",
                PartyMobile = vp?.Mobile,
                Crop = vo.Product ?? "Agricultural Produce",
                Variety = "Standard",
                Quantity = vo.Quantity,
                Unit = vo.Unit ?? "Quintal",
                PricePerUnit = vo.Quantity > 0 ? Math.Round(vo.Amount / vo.Quantity, 2) : vo.Amount,
                TransactionAmount = vo.Amount,
                OtpStatus = string.Equals(vo.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ? "Confirmed" : vo.OtpStatus,
                OtpCode = resolvedOtp,
                RequestDate = vo.SentAt.ToString("yyyy-MM-dd HH:mm"),
                ExpiryDate = vo.ExpiresAt?.ToString("yyyy-MM-dd HH:mm"),
                ConfirmationDate = vo.ConfirmedAt?.ToString("yyyy-MM-dd HH:mm"),
                Notes = "Synced from Vendor Portal"
            };
        }

        private static void ValidateEnteredOtpOrThrow(string? expectedOrHash, DateTime? expiresAt, string? enteredOtp)
        {
            if (expiresAt.HasValue && expiresAt.Value < DateTime.UtcNow)
            {
                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(
                    400, "OTP has expired. Please request a new OTP.");
            }

            var cleanEntered = enteredOtp?.Trim() ?? string.Empty;
            if (string.IsNullOrWhiteSpace(cleanEntered))
            {
                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(
                    400, "Please enter a valid 6-digit OTP code.");
            }

            if (string.IsNullOrWhiteSpace(expectedOrHash))
            {
                return;
            }

            bool matches = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.VerifyAnyOtpFormat(cleanEntered, expectedOrHash);
            if (!matches)
            {
                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(
                    400, "Invalid OTP code entered. Please check and try again.");
            }
        }

        private static void EnsureOtpVerificationAllowedOrThrow(string? status, string? otpStatus)
        {
            if (string.Equals(otpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(otpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Cancelled", StringComparison.OrdinalIgnoreCase))
            {
                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(
                    409, "Rejected or cancelled order cannot be verified.");
            }

            if (string.Equals(otpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(otpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(otpStatus, "Not Required", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(otpStatus, "Bypassed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Accepted", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Processing", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Packed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Shipped", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Dispatched", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "In Transit", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Delivered", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(status, "Completed", StringComparison.OrdinalIgnoreCase))
            {
                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(
                    409, "Order has already been accepted or finalized.");
            }
        }

        private async Task CallFarmerSellVerifyOtpSpAsync(long saleId, long farmerId, string otpCode)
        {
            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync();
            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_FarmerSellVerifyOtpAndDeductStock";
                cmd.CommandType = CommandType.StoredProcedure;

                var pSale = cmd.CreateParameter(); pSale.ParameterName = "p_sale_id"; pSale.Value = saleId; cmd.Parameters.Add(pSale);
                var pFarmer = cmd.CreateParameter(); pFarmer.ParameterName = "p_farmer_id"; pFarmer.Value = farmerId; cmd.Parameters.Add(pFarmer);
                var pOtp = cmd.CreateParameter(); pOtp.ParameterName = "p_otp_code"; pOtp.Value = otpCode.Trim(); cmd.Parameters.Add(pOtp);

                await cmd.ExecuteNonQueryAsync();
            }
            catch (MySqlConnector.MySqlException ex) when (ex.SqlState == "45000")
            {
                int code = ex.Message.Contains("already", StringComparison.OrdinalIgnoreCase) ||
                           ex.Message.Contains("rejected", StringComparison.OrdinalIgnoreCase) ||
                           ex.Message.Contains("cancelled", StringComparison.OrdinalIgnoreCase)
                    ? 409
                    : 400;
                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(code, ex.Message);
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }
        }

        public async Task<MiddlemanConfirmationDto> VerifyOtpAsync(long middlemanId, string id, string enteredOtp)
        {
            var cleanId = id?.Trim() ?? string.Empty;
            var entity = await FindMiddlemanConfirmationAsync(middlemanId, cleanId);

            if (entity == null)
            {
                // Fallback 1: verify a Farmer Portal-initiated sell request directly targeting this Middleman
                var sellOrder = await FindFarmerPortalSellProductQuery(cleanId)
                    .FirstOrDefaultAsync();

                if (sellOrder != null)
                {
                    EnsureOtpVerificationAllowedOrThrow(sellOrder.Status, sellOrder.OtpStatus);
                    ValidateEnteredOtpOrThrow(sellOrder.OtpCode, sellOrder.OtpExpiresAt, enteredOtp);

                    await CallFarmerSellVerifyOtpSpAsync(sellOrder.Id, sellOrder.FarmerId, enteredOtp);
                    await _context.Entry(sellOrder).ReloadAsync();

                    var fm = await _context.Farmers.AsNoTracking().Include(f => f.User)
                        .FirstOrDefaultAsync(f => f.Id == sellOrder.FarmerId);
                    return new MiddlemanConfirmationDto
                    {
                        Id = sellOrder.Id,
                        MiddlemanId = middlemanId,
                        ConfirmationCode = $"CONF-FP-{sellOrder.Id:D4}",
                        TransactionId = sellOrder.SaleCode,
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = fm?.FarmerCode ?? $"FAR-{sellOrder.FarmerId:D4}",
                        PartyName = fm?.User?.FullName ?? fm?.FarmName ?? "Portal Farmer",
                        PartyMobile = fm?.Mobile ?? fm?.User?.Mobile,
                        Crop = sellOrder.CropName,
                        Variety = sellOrder.CropVariety,
                        Quantity = sellOrder.SellingQuantity,
                        Unit = sellOrder.Unit,
                        PricePerUnit = sellOrder.PricePerUnit,
                        TransactionAmount = sellOrder.TotalAmount,
                        OtpStatus = sellOrder.OtpStatus ?? "Verified",
                        OtpCode = sellOrder.OtpCode ?? string.Empty,
                        RequestDate = sellOrder.CreatedAt.ToString("yyyy-MM-dd HH:mm"),
                        ExpiryDate = sellOrder.OtpExpiresAt?.ToString("yyyy-MM-dd HH:mm"),
                        ConfirmationDate = sellOrder.ConfirmedAt?.ToString("yyyy-MM-dd HH:mm"),
                        Notes = sellOrder.Notes
                    };
                }

                // Fallback 2: verify a Vendor Portal-initiated OTP targeting this Middleman
                var vpOtp = await FindVendorInitiatedOtpAsync(middlemanId, cleanId);
                if (vpOtp != null)
                {
                    EnsureOtpVerificationAllowedOrThrow(null, vpOtp.OtpStatus);
                    ValidateEnteredOtpOrThrow(vpOtp.OtpHash, vpOtp.ExpiresAt, enteredOtp);

                    // Validate stock & synchronize incoming vendor order BEFORE marking OTP as Verified
                    await SyncVendorAndCustomerOtpAsync(vpOtp.TransactionCode, isVendor: true, isCustomer: false, newStatus: "Verified", decisionByUserId: middlemanId);

                    var now = DateTime.UtcNow;
                    vpOtp.OtpStatus = "Verified";
                    vpOtp.ConfirmedAt = now;
                    vpOtp.UpdatedAt = now;
                    await _context.SaveChangesAsync();
                    return await MapVendorOtpToDtoAsync(middlemanId, vpOtp);
                }

                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(404, $"Confirmation record '{id}' not found.");
            }

            EnsureOtpVerificationAllowedOrThrow(null, entity.OtpStatus);
            ValidateEnteredOtpOrThrow(entity.OtpCode, entity.ExpiryDate, enteredOtp);

            // Link updates to purchases, vendor sales, customer sales, and Farmer Portal tables
            var txnId = entity.TransactionId?.Trim() ?? string.Empty;
            var isFarmer = string.Equals(entity.PartyType, "Farmer", StringComparison.OrdinalIgnoreCase) ||
                           entity.TransactionType.Contains("Farmer", StringComparison.OrdinalIgnoreCase) ||
                           txnId.StartsWith("PUR-", StringComparison.OrdinalIgnoreCase);

            var isVendor = string.Equals(entity.PartyType, "Vendor", StringComparison.OrdinalIgnoreCase) ||
                           entity.TransactionType.Contains("Vendor", StringComparison.OrdinalIgnoreCase) ||
                           txnId.StartsWith("SAL-", StringComparison.OrdinalIgnoreCase);

            var isCustomer = string.Equals(entity.PartyType, "Customer", StringComparison.OrdinalIgnoreCase) ||
                             entity.TransactionType.Contains("Customer", StringComparison.OrdinalIgnoreCase) ||
                             txnId.StartsWith("CUS-", StringComparison.OrdinalIgnoreCase);

            if (isFarmer)
            {
                var p = await _context.MiddlemanPurchases.FirstOrDefaultAsync(x =>
                    x.PurchaseCode == txnId || x.PurchaseCode.ToLower() == txnId.ToLower() || x.Id.ToString() == txnId);
                if (p != null && (string.Equals(p.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(p.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(p.Status, "Accepted", StringComparison.OrdinalIgnoreCase)))
                {
                    EnsureOtpVerificationAllowedOrThrow(p.Status, p.OtpStatus);
                }

                var sellOrder = await _context.FarmerSellProducts
                    .FirstOrDefaultAsync(s => s.SaleCode == txnId || s.SaleCode.ToLower() == txnId.ToLower());

                if (sellOrder != null)
                {
                    await CallFarmerSellVerifyOtpSpAsync(sellOrder.Id, sellOrder.FarmerId, enteredOtp);
                    await _context.Entry(entity).ReloadAsync();
                    if (p != null) await _context.Entry(p).ReloadAsync();
                    return MapToDto(entity);
                }

                entity.OtpStatus = "Verified";
                entity.ConfirmationDate = DateTime.UtcNow;
                entity.UpdatedAt = DateTime.UtcNow;
                if (p != null)
                {
                    p.OtpStatus = "Verified";
                    p.Status = "Accepted";
                    p.ConfirmationDate = DateTime.UtcNow;
                    p.UpdatedAt = DateTime.UtcNow;
                }
            }
            else if (isVendor)
            {
                var s = await _context.MiddlemanVendorSales.FirstOrDefaultAsync(x =>
                    x.SaleId == txnId || x.SaleId.ToLower() == txnId.ToLower() || x.Id.ToString() == txnId);
                if (s != null) EnsureOtpVerificationAllowedOrThrow(s.Status, s.OtpStatus);

                var now = DateTime.UtcNow;
                entity.OtpStatus = "Verified";
                entity.ConfirmationDate = now;
                entity.UpdatedAt = now;
                if (s != null)
                {
                    s.OtpStatus = "Verified";
                    s.Status = "Accepted";
                    s.ConfirmationDate = now;
                    s.DecisionAt = now;
                    s.DecisionByUserId = middlemanId;
                    s.RejectionReason = null;
                    s.UpdatedAt = now;
                }
                await _context.SaveChangesAsync();
                await SyncVendorAndCustomerOtpAsync(txnId, isVendor: true, isCustomer: false, newStatus: "Verified", decisionByUserId: middlemanId);
            }
            else if (isCustomer)
            {
                var c = await _context.MiddlemanSales.FirstOrDefaultAsync(x =>
                    x.SaleCode == txnId || x.SaleCode.ToLower() == txnId.ToLower() || x.Id.ToString() == txnId);
                if (c != null) EnsureOtpVerificationAllowedOrThrow(c.Status, c.OtpStatus);

                var now = DateTime.UtcNow;
                entity.OtpStatus = "Verified";
                entity.ConfirmationDate = now;
                entity.UpdatedAt = now;
                if (c != null)
                {
                    c.OtpStatus = "Verified";
                    c.Status = "Accepted";
                    c.ConfirmationDate = now;
                    c.DecisionAt = now;
                    c.DecisionByUserId = middlemanId;
                    c.RejectionReason = null;
                    c.UpdatedAt = now;
                }
                await SyncVendorAndCustomerOtpAsync(txnId, isVendor: false, isCustomer: true, newStatus: "Verified", decisionByUserId: middlemanId);
            }
            else
            {
                entity.OtpStatus = "Verified";
                entity.ConfirmationDate = DateTime.UtcNow;
                entity.UpdatedAt = DateTime.UtcNow;
            }

            await _context.SaveChangesAsync();
            return MapToDto(entity);
        }

        public async Task<MiddlemanConfirmationDto> ResendOtpAsync(long middlemanId, string id)
        {
            var cleanId = id?.Trim() ?? string.Empty;
            var freshOtp = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp();
            var freshExpiry = DateTime.UtcNow.AddHours(48);
            var entity = await FindMiddlemanConfirmationAsync(middlemanId, cleanId);

            if (entity == null)
            {
                var sellOrder = await FindFarmerPortalSellProductQuery(cleanId)
                    .FirstOrDefaultAsync();

                if (sellOrder != null)
                {
                    sellOrder.OtpCode = freshOtp;
                    sellOrder.OtpStatus = "Pending";
                    sellOrder.OtpExpiresAt = freshExpiry;
                    sellOrder.UpdatedAt = DateTime.UtcNow;
                    await _context.SaveChangesAsync();
                    AgriPurchaseBilling.Application.Security.OtpSecurityHelper.CacheIssuedOtp(
                        freshOtp,
                        freshExpiry,
                        sellOrder.SaleCode,
                        $"CONF-FP-{sellOrder.Id:D4}");

                    var fm = await _context.Farmers.AsNoTracking().Include(f => f.User)
                        .FirstOrDefaultAsync(f => f.Id == sellOrder.FarmerId);
                    return new MiddlemanConfirmationDto
                    {
                        Id = sellOrder.Id,
                        MiddlemanId = middlemanId,
                        ConfirmationCode = $"CONF-FP-{sellOrder.Id:D4}",
                        TransactionId = sellOrder.SaleCode,
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = fm?.FarmerCode ?? $"FAR-{sellOrder.FarmerId:D4}",
                        PartyName = fm?.User?.FullName ?? fm?.FarmName ?? "Portal Farmer",
                        PartyMobile = fm?.Mobile ?? fm?.User?.Mobile,
                        Crop = sellOrder.CropName,
                        Variety = sellOrder.CropVariety,
                        Quantity = sellOrder.SellingQuantity,
                        Unit = sellOrder.Unit,
                        PricePerUnit = sellOrder.PricePerUnit,
                        TransactionAmount = sellOrder.TotalAmount,
                        OtpStatus = "Pending",
                        OtpCode = sellOrder.OtpCode,
                        RequestDate = sellOrder.CreatedAt.ToString("yyyy-MM-dd HH:mm"),
                        ExpiryDate = sellOrder.OtpExpiresAt?.ToString("yyyy-MM-dd HH:mm"),
                        Notes = sellOrder.Notes
                    };
                }

                var vpOtp = await FindVendorInitiatedOtpAsync(middlemanId, cleanId);
                if (vpOtp != null)
                {
                    vpOtp.OtpHash = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.HashSaltedSha256Otp(freshOtp);
                    vpOtp.OtpStatus = "Pending";
                    vpOtp.ExpiresAt = freshExpiry;
                    vpOtp.UpdatedAt = DateTime.UtcNow;
                    AgriPurchaseBilling.Application.Security.OtpSecurityHelper.CacheIssuedOtp(
                        freshOtp,
                        freshExpiry,
                        vpOtp.Id.ToString(),
                        vpOtp.TransactionCode,
                        vpOtp.ConfirmationCode);
                    await SyncVendorAndCustomerOtpAsync(vpOtp.TransactionCode, isVendor: true, isCustomer: false, newStatus: "Pending", newOtpCode: freshOtp, newExpiry: freshExpiry);
                    await _context.SaveChangesAsync();
                    return await MapVendorOtpToDtoAsync(middlemanId, vpOtp, freshOtp);
                }

                throw new InvalidOperationException($"Confirmation record '{id}' not found.");
            }

            entity.OtpCode = freshOtp;
            entity.OtpStatus = "Pending";
            entity.ExpiryDate = freshExpiry;
            entity.UpdatedAt = DateTime.UtcNow;
            AgriPurchaseBilling.Application.Security.OtpSecurityHelper.CacheIssuedOtp(
                freshOtp,
                freshExpiry,
                entity.TransactionId,
                entity.ConfirmationCode);

            try
            {
                var txnId = entity.TransactionId?.Trim() ?? string.Empty;
                if (!string.IsNullOrEmpty(txnId))
                {
                    var sellOrder = await _context.FarmerSellProducts
                        .FirstOrDefaultAsync(s => s.SaleCode == txnId || s.SaleCode.ToLower() == txnId.ToLower());
                    if (sellOrder != null)
                    {
                        sellOrder.OtpCode = entity.OtpCode;
                        sellOrder.OtpStatus = "Pending";
                        sellOrder.OtpExpiresAt = entity.ExpiryDate;
                        sellOrder.UpdatedAt = DateTime.UtcNow;
                    }

                    bool isVendor = string.Equals(entity.PartyType, "Vendor", StringComparison.OrdinalIgnoreCase) || txnId.StartsWith("SAL-", StringComparison.OrdinalIgnoreCase);
                    bool isCustomer = string.Equals(entity.PartyType, "Customer", StringComparison.OrdinalIgnoreCase) || txnId.StartsWith("CUS-", StringComparison.OrdinalIgnoreCase);
                    if (isVendor || isCustomer)
                    {
                        await SyncVendorAndCustomerOtpAsync(txnId, isVendor, isCustomer, "Pending", newOtpCode: entity.OtpCode, newExpiry: entity.ExpiryDate);
                    }
                }
            }
            catch { }

            await _context.SaveChangesAsync();
            return MapToDto(entity);
        }

        public async Task<MiddlemanConfirmationDto> RejectOtpAsync(long middlemanId, string id, string reason)
        {
            var cleanId = id?.Trim() ?? string.Empty;
            var entity = await FindMiddlemanConfirmationAsync(middlemanId, cleanId);

            if (entity == null)
            {
                var sellOrder = await FindFarmerPortalSellProductQuery(cleanId)
                    .FirstOrDefaultAsync();

                if (sellOrder != null)
                {
                    await CallFarmerOrderRejectSpAsync(sellOrder.FarmerId, sellOrder.SaleCode, reason);
                    await _context.Entry(sellOrder).ReloadAsync();

                    var fm = await _context.Farmers.AsNoTracking().Include(f => f.User)
                        .FirstOrDefaultAsync(f => f.Id == sellOrder.FarmerId);
                    return new MiddlemanConfirmationDto
                    {
                        Id = sellOrder.Id,
                        MiddlemanId = middlemanId,
                        ConfirmationCode = $"CONF-FP-{sellOrder.Id:D4}",
                        TransactionId = sellOrder.SaleCode,
                        TransactionType = "Farmer Purchase",
                        PartyType = "Farmer",
                        PartyId = fm?.FarmerCode ?? $"FAR-{sellOrder.FarmerId:D4}",
                        PartyName = fm?.User?.FullName ?? fm?.FarmName ?? "Portal Farmer",
                        PartyMobile = fm?.Mobile ?? fm?.User?.Mobile,
                        Crop = sellOrder.CropName,
                        Variety = sellOrder.CropVariety,
                        Quantity = sellOrder.SellingQuantity,
                        Unit = sellOrder.Unit,
                        PricePerUnit = sellOrder.PricePerUnit,
                        TransactionAmount = sellOrder.TotalAmount,
                        OtpStatus = string.Equals(sellOrder.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                                    string.Equals(sellOrder.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                                    string.Equals(sellOrder.OtpStatus, "Not Required", StringComparison.OrdinalIgnoreCase)
                            ? sellOrder.OtpStatus
                            : "Cancelled",
                        OtpCode = ResolveAccessibleOtpCode(sellOrder.OtpCode, sellOrder.SaleCode, $"CONF-FP-{sellOrder.Id:D4}"),
                        RequestDate = sellOrder.CreatedAt.ToString("yyyy-MM-dd HH:mm"),
                        ExpiryDate = sellOrder.OtpExpiresAt?.ToString("yyyy-MM-dd HH:mm"),
                        Notes = sellOrder.Notes
                    };
                }

                var vpOtp = await FindVendorInitiatedOtpAsync(middlemanId, cleanId);
                if (vpOtp != null)
                {
                    EnsureOtpVerificationAllowedOrThrow(null, vpOtp.OtpStatus);

                    await SyncVendorAndCustomerOtpAsync(vpOtp.TransactionCode, isVendor: true, isCustomer: false, newStatus: "Rejected", reason: reason, decisionByUserId: middlemanId);
                    vpOtp.OtpStatus = "Cancelled";
                    vpOtp.UpdatedAt = DateTime.UtcNow;
                    await _context.SaveChangesAsync();
                    return await MapVendorOtpToDtoAsync(middlemanId, vpOtp);
                }

                throw new AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException(404, $"Confirmation record '{id}' not found.");
            }

            EnsureOtpVerificationAllowedOrThrow(null, entity.OtpStatus);

            entity.OtpStatus = "Cancelled";
            entity.Notes = $"{entity.Notes} [Rejected: {reason ?? "Declined by party"}]";
            entity.UpdatedAt = DateTime.UtcNow;

            var txnId = entity.TransactionId?.Trim() ?? string.Empty;
            var isFarmer = string.Equals(entity.PartyType, "Farmer", StringComparison.OrdinalIgnoreCase) ||
                           entity.TransactionType.Contains("Farmer", StringComparison.OrdinalIgnoreCase) ||
                           txnId.StartsWith("PUR-", StringComparison.OrdinalIgnoreCase);

            var isVendor = string.Equals(entity.PartyType, "Vendor", StringComparison.OrdinalIgnoreCase) ||
                           entity.TransactionType.Contains("Vendor", StringComparison.OrdinalIgnoreCase) ||
                           txnId.StartsWith("SAL-", StringComparison.OrdinalIgnoreCase);

            var isCustomer = string.Equals(entity.PartyType, "Customer", StringComparison.OrdinalIgnoreCase) ||
                             entity.TransactionType.Contains("Customer", StringComparison.OrdinalIgnoreCase) ||
                             txnId.StartsWith("CUS-", StringComparison.OrdinalIgnoreCase);

            if (isFarmer)
            {
                var p = await _context.MiddlemanPurchases.FirstOrDefaultAsync(x =>
                    x.PurchaseCode == txnId || x.PurchaseCode.ToLower() == txnId.ToLower() || x.Id.ToString() == txnId);
                if (p != null) { p.OtpStatus = "Cancelled"; p.Status = "Rejected"; p.UpdatedAt = DateTime.UtcNow; }

                var sellOrder = await _context.FarmerSellProducts
                    .FirstOrDefaultAsync(s => s.SaleCode == txnId || s.SaleCode.ToLower() == txnId.ToLower());
                if (sellOrder != null)
                {
                    await CallFarmerOrderRejectSpAsync(sellOrder.FarmerId, sellOrder.SaleCode, reason);
                }
            }
            else if (isVendor)
            {
                await SyncVendorAndCustomerOtpAsync(txnId, isVendor: true, isCustomer: false, newStatus: "Rejected", reason: reason, decisionByUserId: middlemanId);
                var s = await _context.MiddlemanVendorSales.FirstOrDefaultAsync(x =>
                    x.SaleId == txnId || x.SaleId.ToLower() == txnId.ToLower() || x.Id.ToString() == txnId);
                if (s != null)
                {
                    var now = DateTime.UtcNow;
                    s.OtpStatus = "Cancelled";
                    s.Status = "Rejected";
                    s.RejectionReason = reason ?? "Declined by party";
                    s.DecisionAt = now;
                    s.DecisionByUserId = middlemanId;
                    s.UpdatedAt = now;
                }
            }
            else if (isCustomer)
            {
                var c = await _context.MiddlemanSales.FirstOrDefaultAsync(x =>
                    x.SaleCode == txnId || x.SaleCode.ToLower() == txnId.ToLower() || x.Id.ToString() == txnId);
                if (c != null)
                {
                    var now = DateTime.UtcNow;
                    c.OtpStatus = "Cancelled";
                    c.Status = "Rejected";
                    c.RejectionReason = reason ?? "Declined by party";
                    c.DecisionAt = now;
                    c.DecisionByUserId = middlemanId;
                    c.UpdatedAt = now;
                }
                await SyncVendorAndCustomerOtpAsync(txnId, isVendor: false, isCustomer: true, newStatus: "Rejected", reason: reason, decisionByUserId: middlemanId);
            }

            if (!string.IsNullOrWhiteSpace(txnId))
            {
                var ledgers = await _context.MiddlemanLedgers
                    .Where(l => l.MiddlemanId == middlemanId &&
                                (l.TransactionId == txnId || l.TransactionId.ToLower() == txnId.ToLower()))
                    .ToListAsync();
                foreach (var led in ledgers)
                {
                    if (!string.Equals(led.Status, "Paid", StringComparison.OrdinalIgnoreCase) &&
                        !string.Equals(led.Status, "Settled", StringComparison.OrdinalIgnoreCase))
                    {
                        led.Status = "Cancelled";
                        led.OutstandingAmount = 0m;
                        led.UpdatedAt = DateTime.UtcNow;
                    }
                }
            }

            await _context.SaveChangesAsync();
            return MapToDto(entity);
        }

        private static MiddlemanConfirmationDto MapToDto(MiddlemanConfirmation x)
        {
            return new MiddlemanConfirmationDto
            {
                Id = x.Id,
                MiddlemanId = x.MiddlemanId,
                ConfirmationCode = x.ConfirmationCode,
                TransactionId = x.TransactionId,
                TransactionType = x.TransactionType,
                PartyType = x.PartyType,
                PartyId = x.PartyId,
                PartyName = x.PartyName,
                PartyMobile = x.PartyMobile,
                Crop = x.Crop,
                Variety = x.Variety,
                Quantity = x.Quantity,
                Unit = x.Unit,
                PricePerUnit = x.PricePerUnit,
                TransactionAmount = x.TransactionAmount,
                OtpStatus = x.OtpStatus,
                OtpCode = ResolveAccessibleOtpCode(x.OtpCode, x.TransactionId, x.ConfirmationCode),
                RequestDate = x.RequestDate.ToString("yyyy-MM-dd HH:mm"),
                ExpiryDate = x.ExpiryDate?.ToString("yyyy-MM-dd HH:mm"),
                ConfirmationDate = x.ConfirmationDate?.ToString("yyyy-MM-dd HH:mm"),
                Notes = x.Notes
            };
        }
    }
}
