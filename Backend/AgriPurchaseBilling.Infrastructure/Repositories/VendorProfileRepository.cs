using System.Data.Common;
using System.Globalization;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public sealed class VendorProfileRepository : IVendorProfileRepository
    {
        private readonly VendorPortalDb _db;

        public VendorProfileRepository(VendorPortalDb db)
        {
            _db = db;
        }

        public Task<VendorProfile?> GetOrCreateProfileByUserIdAsync(
            long userId,
            CancellationToken cancellationToken = default) =>
            _db.ProcAsync(
                "sp_VendorProfile_GetOrCreateByUserId",
                new (string, object?)[] { ("p_user_id", userId) },
                ReadFirstProfileAsync,
                cancellationToken);

        public Task<List<VendorProfile>> GetAllProfilesAsync(
            CancellationToken cancellationToken = default) =>
            _db.ProcAsync(
                "sp_VendorProfile_GetAll",
                Array.Empty<(string, object?)>(),
                ReadProfileListAsync,
                cancellationToken);

        public Task<VendorProfile?> GetProfileByIdAsync(
            long id,
            CancellationToken cancellationToken = default) =>
            _db.ProcAsync(
                "sp_VendorProfile_GetById",
                new (string, object?)[] { ("p_id", id) },
                ReadFirstProfileAsync,
                cancellationToken);

        public async Task<VendorProfile?> UpdateProfileAsync(
            long id,
            UpdateVendorProfileRequest request,
            CancellationToken cancellationToken = default)
        {
            var gstin = (request.Gstin ?? string.Empty).Trim().ToUpperInvariant();
            try
            {
                return await _db.ProcAsync(
                    "sp_VendorProfile_Update",
                    new (string, object?)[]
                    {
                        ("p_id", id),
                        ("p_owner_name", string.IsNullOrWhiteSpace(request.OwnerName) ? null : request.OwnerName.Trim()),
                        ("p_email", string.IsNullOrWhiteSpace(request.Email) ? null : request.Email.Trim()),
                        ("p_business_name", (request.BusinessName ?? string.Empty).Trim()),
                        ("p_gstin", gstin.Length == 0 ? null : gstin),
                        ("p_business_reg_number", (request.BusinessRegistrationNumber ?? string.Empty).Trim()),
                        ("p_apmc_license_number", string.IsNullOrWhiteSpace(request.ApmcLicenseNumber) ? null : request.ApmcLicenseNumber.Trim()),
                        ("p_business_type", (request.BusinessType ?? string.Empty).Trim()),
                        ("p_business_address", (request.BusinessAddress ?? string.Empty).Trim()),
                        ("p_district", (request.District ?? string.Empty).Trim()),
                        ("p_state", (request.State ?? string.Empty).Trim()),
                        ("p_pin_code", (request.PinCode ?? string.Empty).Trim()),
                    },
                    ReadFirstProfileAsync,
                    cancellationToken);
            }
            catch (VendorPortalException ex) when (ex.StatusCode == 409)
            {
                throw new VendorProfileConflictException(ex.Message);
            }
        }

        public Task<List<VendorBankAccount>> GetAllPrimaryBanksAsync(
            CancellationToken cancellationToken = default) =>
            _db.ProcAsync(
                "sp_VendorProfile_GetAllPrimaryBanks",
                Array.Empty<(string, object?)>(),
                ReadBankListAsync,
                cancellationToken);

        public Task<VendorBankAccount?> GetPrimaryBankAsync(
            long vendorProfileId,
            CancellationToken cancellationToken = default) =>
            _db.ProcAsync(
                "sp_VendorProfile_GetPrimaryBank",
                new (string, object?)[] { ("p_vendor_profile_id", vendorProfileId) },
                ReadFirstBankAsync,
                cancellationToken);

        public async Task<bool> UpsertBankAsync(
            long vendorProfileId,
            UpdateVendorBankDetailsRequest request,
            CancellationToken cancellationToken = default) =>
            await _db.ProcAsync(
                "sp_VendorProfile_UpsertBank",
                new (string, object?)[]
                {
                    ("p_vendor_profile_id", vendorProfileId),
                    ("p_account_holder_name", (request.AccountHolderName ?? string.Empty).Trim()),
                    ("p_bank_name", (request.BankName ?? string.Empty).Trim()),
                    ("p_branch_name", (request.BranchName ?? string.Empty).Trim()),
                    ("p_account_number", (request.AccountNumber ?? string.Empty).Trim()),
                    ("p_ifsc_code", (request.IfscCode ?? string.Empty).Trim().ToUpperInvariant()),
                    ("p_upi_id", string.IsNullOrWhiteSpace(request.UpiId) ? null : request.UpiId.Trim()),
                },
                RowMapper.ReadScalarLongAsync,
                cancellationToken) > 0;

        public async Task<bool> UpsertUpiAsync(
            long vendorProfileId,
            string? upiId,
            CancellationToken cancellationToken = default) =>
            await _db.ProcAsync(
                "sp_VendorProfile_UpsertUpi",
                new (string, object?)[]
                {
                    ("p_vendor_profile_id", vendorProfileId),
                    ("p_upi_id", string.IsNullOrWhiteSpace(upiId) ? null : upiId.Trim()),
                },
                RowMapper.ReadScalarLongAsync,
                cancellationToken) > 0;

        public async Task<bool> IsMobileInUseAsync(
            long userId,
            string mobile,
            CancellationToken cancellationToken = default) =>
            await _db.ProcAsync(
                "sp_VendorProfile_IsMobileInUse",
                new (string, object?)[]
                {
                    ("p_user_id", userId),
                    ("p_mobile", mobile),
                },
                RowMapper.ReadScalarLongAsync,
                cancellationToken) > 0;

        public async Task<bool> HasRecentMobileChangeOtpAsync(
            long userId,
            DateTime sinceUtc,
            CancellationToken cancellationToken = default) =>
            await _db.ProcAsync(
                "sp_VendorProfile_HasRecentMobileOtp",
                new (string, object?)[]
                {
                    ("p_purpose", $"VendorMobileChange:{userId}"),
                    ("p_since_utc", sinceUtc),
                },
                RowMapper.ReadScalarLongAsync,
                cancellationToken) > 0;

        public async Task<bool> UpdateMobileWithHistoryAsync(
            long userId,
            string mobile,
            CancellationToken cancellationToken = default) =>
            await _db.ProcAsync(
                "sp_VendorProfile_UpdateMobileWithHistory",
                new (string, object?)[]
                {
                    ("p_user_id", userId),
                    ("p_new_mobile", mobile),
                },
                RowMapper.ReadScalarLongAsync,
                cancellationToken) > 0;

        private static async Task<VendorProfile?> ReadFirstProfileAsync(DbDataReader reader)
        {
            var list = await ReadProfileListAsync(reader);
            return list.Count > 0 ? list[0] : null;
        }

        private static async Task<List<VendorProfile>> ReadProfileListAsync(DbDataReader reader)
        {
            var results = new List<VendorProfile>();
            while (await reader.ReadAsync())
            {
                long id = Convert.ToInt64(reader["Id"], CultureInfo.InvariantCulture);
                long? vendorId = IsNull(reader, "VendorId") ? null : Convert.ToInt64(reader["VendorId"], CultureInfo.InvariantCulture);
                string vendorCode = GetStr(reader, "VendorCode");
                long? vendorUserId = HasColumn(reader, "VendorUserId") && !IsNull(reader, "VendorUserId")
                    ? Convert.ToInt64(reader["VendorUserId"], CultureInfo.InvariantCulture)
                    : null;

                var profile = new VendorProfile
                {
                    Id = id,
                    VendorId = vendorId,
                    VendorCode = vendorCode,
                    BusinessName = GetStr(reader, "BusinessName"),
                    OwnerName = GetStr(reader, "OwnerName"),
                    Mobile = GetStr(reader, "Mobile"),
                    Email = GetStr(reader, "Email"),
                    Gstin = IsNull(reader, "Gstin") ? null : GetStr(reader, "Gstin"),
                    BusinessRegNumber = GetStr(reader, "BusinessRegNumber"),
                    ApmcLicenseNumber = IsNull(reader, "ApmcLicenseNumber") ? null : GetStr(reader, "ApmcLicenseNumber"),
                    BusinessType = GetStr(reader, "BusinessType"),
                    BusinessAddress = GetStr(reader, "BusinessAddress"),
                    District = GetStr(reader, "District"),
                    State = GetStr(reader, "State"),
                    PinCode = GetStr(reader, "PinCode"),
                    IsActive = GetBool(reader, "IsActive"),
                    IsVerified = GetBool(reader, "IsVerified"),
                    OtpSecurityEnabled = GetBool(reader, "OtpSecurityEnabled"),
                    GstBillingEnabled = GetBool(reader, "GstBillingEnabled"),
                    ComplianceUpdatedAt = GetNullableUtc(reader, "ComplianceUpdatedAt"),
                    CreatedAt = GetNullableUtc(reader, "CreatedAt") ?? DateTime.UtcNow,
                    UpdatedAt = GetNullableUtc(reader, "UpdatedAt") ?? DateTime.UtcNow,
                    Vendor = vendorId.HasValue && vendorUserId.HasValue
                        ? new Vendor
                        {
                            Id = vendorId.Value,
                            UserId = vendorUserId.Value,
                            VendorCode = vendorCode,
                        }
                        : null,
                };
                results.Add(profile);
            }
            return results;
        }

        private static async Task<VendorBankAccount?> ReadFirstBankAsync(DbDataReader reader)
        {
            var list = await ReadBankListAsync(reader);
            return list.Count > 0 ? list[0] : null;
        }

        private static async Task<List<VendorBankAccount>> ReadBankListAsync(DbDataReader reader)
        {
            var results = new List<VendorBankAccount>();
            while (await reader.ReadAsync())
            {
                results.Add(new VendorBankAccount
                {
                    Id = Convert.ToInt64(reader["Id"], CultureInfo.InvariantCulture),
                    VendorProfileId = Convert.ToInt64(reader["VendorProfileId"], CultureInfo.InvariantCulture),
                    AccountHolderName = GetStr(reader, "AccountHolderName"),
                    BankName = GetStr(reader, "BankName"),
                    BranchName = GetStr(reader, "BranchName"),
                    AccountNumber = GetStr(reader, "AccountNumber"),
                    IfscCode = GetStr(reader, "IfscCode"),
                    UpiId = HasColumn(reader, "UpiId") && !IsNull(reader, "UpiId") ? GetStr(reader, "UpiId") : null,
                    IsPrimary = GetBool(reader, "IsPrimary"),
                    CreatedAt = GetNullableUtc(reader, "CreatedAt") ?? DateTime.UtcNow,
                    UpdatedAt = GetNullableUtc(reader, "UpdatedAt") ?? DateTime.UtcNow,
                });
            }
            return results;
        }

        private static bool HasColumn(DbDataReader reader, string name)
        {
            for (int i = 0; i < reader.FieldCount; i++)
            {
                if (string.Equals(reader.GetName(i), name, StringComparison.OrdinalIgnoreCase))
                    return true;
            }
            return false;
        }

        private static bool IsNull(DbDataReader reader, string name)
        {
            int idx = reader.GetOrdinal(name);
            return reader.IsDBNull(idx);
        }

        private static string GetStr(DbDataReader reader, string name)
        {
            int idx = reader.GetOrdinal(name);
            return reader.IsDBNull(idx) ? string.Empty : Convert.ToString(reader.GetValue(idx), CultureInfo.InvariantCulture) ?? string.Empty;
        }

        private static bool GetBool(DbDataReader reader, string name)
        {
            int idx = reader.GetOrdinal(name);
            if (reader.IsDBNull(idx)) return false;
            var val = reader.GetValue(idx);
            return val is bool b ? b : Convert.ToInt64(val, CultureInfo.InvariantCulture) != 0;
        }

        private static DateTime? GetNullableUtc(DbDataReader reader, string name)
        {
            int idx = reader.GetOrdinal(name);
            if (reader.IsDBNull(idx)) return null;
            var dt = Convert.ToDateTime(reader.GetValue(idx), CultureInfo.InvariantCulture);
            return dt.Kind == DateTimeKind.Unspecified ? DateTime.SpecifyKind(dt, DateTimeKind.Utc) : dt;
        }
    }
}
