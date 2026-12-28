using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Helpers;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using MySqlConnector;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanProfileService : IMiddlemanProfileService
    {
        private readonly AppDbContext _context;

        public MiddlemanProfileService(AppDbContext context) => _context = context;

        public async Task<MiddlemanProfileDto?> GetByUserIdAsync(long userId, CancellationToken ct)
        {
            var profile = await ReadProfileFromSpAsync(
                "sp_MiddlemanProfile_GetByUserId",
                new[] { ("@p_user_id", (object?)userId) },
                ct);
            return profile == null ? null : Map(profile);
        }

        public async Task<MiddlemanProfileDto?> GetByIdAsync(long profileId, CancellationToken ct)
        {
            var profile = await ReadProfileFromSpAsync(
                "sp_MiddlemanProfile_GetById",
                new[] { ("@p_profile_id", (object?)profileId) },
                ct);
            return profile == null ? null : Map(profile);
        }

        public async Task<MiddlemanProfileDto?> UpdateAsync(long profileId, long userId, UpdateMiddlemanProfileRequest request, CancellationToken ct)
        {
            string? normalizedUpi = null;
            bool updateUpi = !request.LocationOnly && request.UpiId != null;
            if (updateUpi)
            {
                var (isValidUpi, validUpi, upiError) = PaymentCalculationHelper.NormalizeAndValidateUpiId(request.UpiId);
                if (!isValidUpi)
                {
                    throw new ArgumentException(upiError ?? "Invalid UPI ID format (e.g. username@upi).");
                }
                normalizedUpi = validUpi;
            }

            decimal? lat = request.Latitude.HasValue && request.Longitude.HasValue
                ? Math.Round(request.Latitude.Value, 7, MidpointRounding.AwayFromZero)
                : null;
            decimal? lng = request.Latitude.HasValue && request.Longitude.HasValue
                ? Math.Round(request.Longitude.Value, 7, MidpointRounding.AwayFromZero)
                : null;

            var profile = await ReadProfileFromSpAsync(
                "sp_MiddlemanProfile_Update",
                new[]
                {
                    ("@p_profile_id", (object?)profileId),
                    ("@p_user_id", userId),
                    ("@p_location_only", request.LocationOnly ? 1 : 0),
                    ("@p_registered_business_name", request.RegisteredBusinessName?.Trim()),
                    ("@p_business_logo_url", Clean(request.BusinessLogoUrl)),
                    ("@p_registration_license_no", Clean(request.RegistrationLicenseNo)),
                    ("@p_gstin", Clean(request.Gstin)?.ToUpperInvariant()),
                    ("@p_owner_name", request.OwnerName?.Trim()),
                    ("@p_mobile", request.Mobile?.Trim()),
                    ("@p_email", Clean(request.Email)),
                    ("@p_premises_address", Clean(request.PremisesAddress)),
                    ("@p_village_area", Clean(request.VillageArea)),
                    ("@p_mandal", Clean(request.Mandal)),
                    ("@p_district", Clean(request.District)),
                    ("@p_state", Clean(request.State)),
                    ("@p_pin_code", Clean(request.PinCode)),
                    ("@p_country", Clean(request.Country)),
                    ("@p_latitude", lat),
                    ("@p_longitude", lng),
                    ("@p_account_holder_name", Clean(request.AccountHolderName)),
                    ("@p_bank_name", Clean(request.BankName)),
                    ("@p_account_number", Clean(request.AccountNumber)),
                    ("@p_ifsc_code", Clean(request.IfscCode)?.ToUpperInvariant()),
                    ("@p_branch_name", Clean(request.BranchName)),
                    ("@p_update_upi", updateUpi ? 1 : 0),
                    ("@p_upi_id", normalizedUpi)
                },
                ct);

            return profile == null ? null : Map(profile);
        }

        public async Task<MiddlemanUpiDetailsDto?> GetUpiDetailsAsync(long userId, CancellationToken ct)
        {
            var settings = await ReadPaymentSettingsAsync(userId, reveal: false, ct);
            if (settings == null) return null;

            return new MiddlemanUpiDetailsDto
            {
                MiddlemanUserId = settings.MiddlemanUserId,
                SellerName = settings.SellerName,
                UpiId = settings.UpiId,
                UpiQrData = settings.UpiQrData,
                UpiQrImageBase64 = settings.UpiQrImageBase64,
                IsUpiAvailable = settings.IsUpiAvailable,
                LastUpdatedAt = settings.LastUpdatedAt
            };
        }

        public async Task<MiddlemanUpiDetailsDto?> UpdateUpiDetailsAsync(long userId, UpdateMiddlemanUpiRequest request, CancellationToken ct)
        {
            var (isValidUpi, normalizedUpi, upiError) = PaymentCalculationHelper.NormalizeAndValidateUpiId(request?.UpiId);
            if (!isValidUpi)
            {
                throw new ArgumentException(upiError ?? "Invalid UPI ID format (e.g. username@upi).");
            }

            string? connStr = _context.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                throw new InvalidOperationException("Database connection string is not configured.");

            await using var conn = new MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            await using (var cmd = new MySqlCommand("CALL sp_MiddlemanProfile_UpsertUpi(@p_user_id, @p_upi_id);", conn))
            {
                cmd.Parameters.AddWithValue("@p_user_id", userId);
                cmd.Parameters.AddWithValue("@p_upi_id", (object?)normalizedUpi ?? DBNull.Value);
                var scalar = await cmd.ExecuteScalarAsync(ct);
                if (scalar == null || scalar == DBNull.Value || Convert.ToInt64(scalar) <= 0)
                {
                    return null;
                }
            }

            return await GetUpiDetailsAsync(userId, ct);
        }

        public Task<MiddlemanBankDetailsDto?> GetBankDetailsAsync(long userId, bool reveal, CancellationToken ct) =>
            ReadPaymentSettingsAsync(userId, reveal, ct);

        private async Task<MiddlemanBankDetailsDto?> ReadPaymentSettingsAsync(long userId, bool reveal, CancellationToken ct)
        {
            string? connStr = _context.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                throw new InvalidOperationException("Database connection string is not configured.");

            await using var conn = new MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            await using var cmd = new MySqlCommand("CALL sp_MiddlemanProfile_GetPaymentSettings(@p_user_id);", conn);
            cmd.Parameters.AddWithValue("@p_user_id", userId);

            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct)) return null;

            long resolvedUserId = r.GetInt64(r.GetOrdinal("UserId"));
            string businessName = ReadOptString(r, "RegisteredBusinessName") ?? string.Empty;
            string ownerName = ReadOptString(r, "OwnerName") ?? string.Empty;
            string sellerName = !string.IsNullOrWhiteSpace(businessName) ? businessName.Trim() : ownerName.Trim();
            string? accHolder = ReadOptString(r, "AccountHolderName");
            string? bankName = ReadOptString(r, "BankName");
            string? branchName = ReadOptString(r, "BranchName");
            string? rawAcc = ReadOptString(r, "AccountNumber");
            string? ifsc = ReadOptString(r, "IfscCode");
            string? upiId = ReadOptString(r, "UpiId");
            DateTime? updatedAt = r.IsDBNull(r.GetOrdinal("UpdatedAt"))
                ? null
                : DateTime.SpecifyKind(r.GetDateTime(r.GetOrdinal("UpdatedAt")), DateTimeKind.Utc);

            bool hasBank = !string.IsNullOrWhiteSpace(rawAcc) && !string.IsNullOrWhiteSpace(ifsc);
            string displayAcc = string.Empty;
            if (!string.IsNullOrWhiteSpace(rawAcc))
            {
                string trimmedAcc = rawAcc.Trim();
                displayAcc = reveal || trimmedAcc.Length <= 4
                    ? trimmedAcc
                    : new string('X', trimmedAcc.Length - 4) + trimmedAcc[^4..];
            }

            string? normalizedUpi = string.IsNullOrWhiteSpace(upiId) ? null : upiId.Trim();
            string? upiQrData = PaymentCalculationHelper.BuildUpiQrData(normalizedUpi, sellerName);
            string? upiQrImage = PaymentCalculationHelper.GenerateUpiQrImageBase64(upiQrData);

            return new MiddlemanBankDetailsDto
            {
                MiddlemanUserId = resolvedUserId,
                SellerName = sellerName,
                AccountHolderName = !string.IsNullOrWhiteSpace(accHolder) ? accHolder : (hasBank ? sellerName : null),
                BankName = bankName,
                BranchName = branchName,
                AccountNumber = string.IsNullOrEmpty(displayAcc) ? null : displayAcc,
                IsMasked = !reveal && hasBank,
                IfscCode = ifsc,
                UpiId = normalizedUpi,
                UpiQrData = upiQrData,
                UpiQrImageBase64 = upiQrImage,
                IsUpiAvailable = normalizedUpi != null,
                IsBankTransferAvailable = hasBank,
                LastUpdatedAt = updatedAt
            };
        }

        private async Task<MiddlemanProfile?> ReadProfileFromSpAsync(
            string procedureName,
            IEnumerable<(string Name, object? Value)> parameters,
            CancellationToken ct)
        {
            string? connStr = _context.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                throw new InvalidOperationException("Database connection string is not configured.");

            await using var conn = new MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            await using var cmd = new MySqlCommand(procedureName, conn)
            {
                CommandType = System.Data.CommandType.StoredProcedure
            };
            foreach (var (name, value) in parameters)
            {
                cmd.Parameters.AddWithValue(name, value ?? DBNull.Value);
            }

            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct)) return null;

            return new MiddlemanProfile
            {
                Id = r.GetInt64(r.GetOrdinal("Id")),
                UserId = r.GetInt64(r.GetOrdinal("UserId")),
                MiddlemanPortalId = ReadOptString(r, "MiddlemanPortalId") ?? string.Empty,
                BusinessLogoUrl = ReadOptString(r, "BusinessLogoUrl"),
                RegisteredBusinessName = ReadOptString(r, "RegisteredBusinessName") ?? string.Empty,
                RegistrationLicenseNo = ReadOptString(r, "RegistrationLicenseNo"),
                Gstin = ReadOptString(r, "Gstin"),
                OwnerName = ReadOptString(r, "OwnerName") ?? string.Empty,
                Mobile = ReadOptString(r, "Mobile") ?? string.Empty,
                Email = ReadOptString(r, "Email"),
                PremisesAddress = ReadOptString(r, "PremisesAddress"),
                VillageArea = ReadOptString(r, "VillageArea"),
                Mandal = ReadOptString(r, "Mandal"),
                District = ReadOptString(r, "District"),
                State = ReadOptString(r, "State"),
                PinCode = ReadOptString(r, "PinCode"),
                Country = ReadOptString(r, "Country"),
                Latitude = ReadOptDecimal(r, "Latitude"),
                Longitude = ReadOptDecimal(r, "Longitude"),
                AccountHolderName = ReadOptString(r, "AccountHolderName"),
                BankName = ReadOptString(r, "BankName"),
                AccountNumber = ReadOptString(r, "AccountNumber"),
                IfscCode = ReadOptString(r, "IfscCode"),
                BranchName = ReadOptString(r, "BranchName"),
                UpiId = ReadOptString(r, "UpiId"),
                CreatedAt = DateTime.SpecifyKind(r.GetDateTime(r.GetOrdinal("CreatedAt")), DateTimeKind.Utc),
                UpdatedAt = DateTime.SpecifyKind(r.GetDateTime(r.GetOrdinal("UpdatedAt")), DateTimeKind.Utc)
            };
        }

        private static decimal? ReadOptDecimal(System.Data.Common.DbDataReader r, string col)
        {
            int idx = r.GetOrdinal(col);
            return r.IsDBNull(idx) ? null : r.GetDecimal(idx);
        }

        private static string? ReadOptString(System.Data.Common.DbDataReader r, string col)
        {
            int idx = r.GetOrdinal(col);
            return r.IsDBNull(idx) ? null : r.GetString(idx);
        }

        private static string? Clean(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();

        private static MiddlemanProfileDto Map(MiddlemanProfile p)
        {
            string sellerName = !string.IsNullOrWhiteSpace(p.RegisteredBusinessName)
                ? p.RegisteredBusinessName.Trim()
                : (p.OwnerName ?? string.Empty).Trim();
            string? upiId = string.IsNullOrWhiteSpace(p.UpiId) ? null : p.UpiId.Trim();
            string? upiQrData = PaymentCalculationHelper.BuildUpiQrData(upiId, sellerName);
            string? upiQrImage = PaymentCalculationHelper.GenerateUpiQrImageBase64(upiQrData);
            bool hasBank = !string.IsNullOrWhiteSpace(p.AccountNumber) && !string.IsNullOrWhiteSpace(p.IfscCode);

            return new MiddlemanProfileDto
            {
                Id = p.Id,
                UserId = p.UserId,
                MiddlemanPortalId = p.MiddlemanPortalId,
                BusinessLogoUrl = p.BusinessLogoUrl,
                RegisteredBusinessName = p.RegisteredBusinessName ?? string.Empty,
                RegistrationLicenseNo = p.RegistrationLicenseNo,
                Gstin = p.Gstin,
                OwnerName = p.OwnerName ?? string.Empty,
                Mobile = p.Mobile ?? string.Empty,
                Email = p.Email,
                PremisesAddress = p.PremisesAddress,
                VillageArea = p.VillageArea,
                Mandal = p.Mandal,
                District = p.District,
                State = p.State,
                PinCode = p.PinCode,
                Country = string.IsNullOrWhiteSpace(p.Country) ? "India" : p.Country,
                Latitude = p.Latitude,
                Longitude = p.Longitude,
                AccountHolderName = p.AccountHolderName,
                BankName = p.BankName,
                AccountNumber = p.AccountNumber,
                IfscCode = p.IfscCode,
                BranchName = p.BranchName,
                UpiId = upiId,
                UpiQrData = upiQrData,
                UpiQrImageBase64 = upiQrImage,
                IsUpiAvailable = upiId != null,
                IsBankTransferAvailable = hasBank,
                CreatedAt = p.CreatedAt,
                UpdatedAt = p.UpdatedAt
            };
        }
    }
}
