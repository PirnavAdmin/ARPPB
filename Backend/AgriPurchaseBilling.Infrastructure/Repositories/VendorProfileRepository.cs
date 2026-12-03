using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Domain.Enums;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public sealed class VendorProfileRepository : IVendorProfileRepository
    {
        private readonly AppDbContext _context;

        public VendorProfileRepository(AppDbContext context)
        {
            _context = context;
        }

        // The context uses a retrying execution strategy, which refuses a manual transaction unless the whole unit
        // of work runs through the strategy (otherwise every call fails with "does not support user-initiated transactions").
        public Task<VendorProfile?> GetOrCreateProfileByUserIdAsync(
            long userId,
            CancellationToken cancellationToken = default) =>
            _context.Database.CreateExecutionStrategy().ExecuteAsync(
                () => GetOrCreateProfileCoreAsync(userId, cancellationToken));

        private async Task<VendorProfile?> GetOrCreateProfileCoreAsync(
            long userId,
            CancellationToken cancellationToken)
        {
            await using var transaction = await _context.Database
                .BeginTransactionAsync(cancellationToken);

            var user = await _context.Users.FirstOrDefaultAsync(
                x => x.Id == userId && x.Role == UserRole.Vendor,
                cancellationToken);
            if (user == null)
            {
                await transaction.RollbackAsync(cancellationToken);
                return null;
            }

            var vendor = await _context.Vendors.FirstOrDefaultAsync(
                x => x.UserId == userId,
                cancellationToken);

            if (vendor == null)
            {
                vendor = new Vendor
                {
                    UserId = user.Id,
                    VendorCode = $"VEN-{user.CreatedAt.Year}-{user.Id:D4}",
                    CreatedAt = user.CreatedAt,
                    UpdatedAt = DateTime.UtcNow
                };
                _context.Vendors.Add(vendor);
                await _context.SaveChangesAsync(cancellationToken);
            }

            // The vendor's own profile is the one linked by vendor id. An unlinked row is adopted only when both the
            // code and the mobile match, so a new vendor never inherits someone else's profile or bank details.
            var profile = await _context.VendorProfiles.FirstOrDefaultAsync(
                    x => x.VendorId == vendor.Id,
                    cancellationToken)
                ?? await _context.VendorProfiles.FirstOrDefaultAsync(
                    x => x.VendorId == null && x.VendorCode == vendor.VendorCode && x.Mobile == user.Mobile,
                    cancellationToken);

            if (profile == null)
            {
                // Vendor codes are unique per profile: if another row already holds this one, add the vendor id.
                var codeTaken = await _context.VendorProfiles.AnyAsync(
                    x => x.VendorCode == vendor.VendorCode,
                    cancellationToken);

                profile = new VendorProfile
                {
                    VendorId = vendor.Id,
                    VendorCode = codeTaken ? $"{vendor.VendorCode}-{vendor.Id}" : vendor.VendorCode,
                    BusinessName = user.FullName,
                    OwnerName = user.FullName,
                    Mobile = user.Mobile,
                    Email = user.Email ?? string.Empty,
                    Gstin = string.Empty,
                    BusinessRegNumber = string.Empty,
                    BusinessType = string.Empty,
                    BusinessAddress = string.Empty,
                    District = string.Empty,
                    State = string.Empty,
                    PinCode = string.Empty,
                    IsActive = user.IsActive,
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                };
                _context.VendorProfiles.Add(profile);
            }
            else
            {
                bool profileChanged = false;
                if (profile.VendorId == null)
                {
                    profile.VendorId = vendor.Id;
                    profileChanged = true;
                }
                if (profile.Mobile != user.Mobile)
                {
                    profile.Mobile = user.Mobile;
                    profileChanged = true;
                }
                if (profile.OwnerName != user.FullName)
                {
                    profile.OwnerName = user.FullName;
                    profileChanged = true;
                }
                if (profile.Email != (user.Email ?? string.Empty))
                {
                    profile.Email = user.Email ?? string.Empty;
                    profileChanged = true;
                }
                if (profileChanged)
                {
                    profile.UpdatedAt = DateTime.UtcNow;
                }
            }

            await _context.SaveChangesAsync(cancellationToken);
            await transaction.CommitAsync(cancellationToken);
            return profile;
        }

        public Task<List<VendorProfile>> GetAllProfilesAsync(
            CancellationToken cancellationToken = default) =>
            _context.VendorProfiles.AsNoTracking()
                .OrderBy(x => x.Id)
                .ToListAsync(cancellationToken);

        public Task<VendorProfile?> GetProfileByIdAsync(
            long id,
            CancellationToken cancellationToken = default) =>
            _context.VendorProfiles.AsNoTracking()
                .Include(x => x.Vendor)
                .FirstOrDefaultAsync(x => x.Id == id, cancellationToken);

        public async Task<VendorProfile?> UpdateProfileAsync(
            long id,
            UpdateVendorProfileRequest request,
            CancellationToken cancellationToken = default)
        {
            var profile = await _context.VendorProfiles
                .Include(x => x.Vendor)
                .FirstOrDefaultAsync(x => x.Id == id, cancellationToken);
            if (profile == null)
            {
                return null;
            }

            var now = DateTime.UtcNow;
            var gstin = (request.Gstin ?? string.Empty).Trim().ToUpperInvariant();
            if (gstin.Length > 0 &&
                await _context.VendorProfiles.AnyAsync(x => x.Id != id && x.Gstin == gstin, cancellationToken))
            {
                throw new VendorProfileConflictException("This GSTIN is already registered to another vendor.");
            }

            // Owner name and email live on the user account (the vendor's login identity).
            var user = profile.Vendor == null
                ? null
                : await _context.Users.FirstOrDefaultAsync(x => x.Id == profile.Vendor.UserId, cancellationToken);
            if (user != null)
            {
                var email = request.Email?.Trim();
                if (!string.IsNullOrEmpty(email) && !string.Equals(user.Email, email, StringComparison.OrdinalIgnoreCase))
                {
                    if (await _context.Users.AnyAsync(x => x.Id != user.Id && x.Email == email, cancellationToken))
                    {
                        throw new VendorProfileConflictException("This email address is already registered to another account.");
                    }
                    user.Email = email;
                    profile.Email = email;
                    user.UpdatedAt = now;
                }

                var owner = request.OwnerName?.Trim();
                if (!string.IsNullOrEmpty(owner) && user.FullName != owner)
                {
                    user.FullName = owner;
                    profile.OwnerName = owner;
                    user.UpdatedAt = now;
                }
            }

            profile.BusinessName = (request.BusinessName ?? string.Empty).Trim();
            profile.Gstin = gstin.Length == 0 ? null : gstin;
            profile.GstBillingEnabled = gstin.Length > 0;
            profile.ApmcLicenseNumber = string.IsNullOrWhiteSpace(request.ApmcLicenseNumber) ? null : request.ApmcLicenseNumber.Trim();
            profile.BusinessRegNumber = (request.BusinessRegistrationNumber ?? string.Empty).Trim();
            profile.BusinessType = (request.BusinessType ?? string.Empty).Trim();
            profile.BusinessAddress = (request.BusinessAddress ?? string.Empty).Trim();
            profile.District = (request.District ?? string.Empty).Trim();
            profile.State = (request.State ?? string.Empty).Trim();
            profile.PinCode = (request.PinCode ?? string.Empty).Trim();
            profile.UpdatedAt = now;
            profile.ComplianceUpdatedAt = now;

            await _context.SaveChangesAsync(cancellationToken);
            return profile;
        }

        public Task<List<VendorBankAccount>> GetAllPrimaryBanksAsync(
            CancellationToken cancellationToken = default) =>
            _context.VendorBankAccounts.AsNoTracking()
                .Where(x => x.IsPrimary)
                .OrderBy(x => x.Id)
                .ToListAsync(cancellationToken);

        public Task<VendorBankAccount?> GetPrimaryBankAsync(
            long vendorProfileId,
            CancellationToken cancellationToken = default) =>
            _context.VendorBankAccounts.AsNoTracking()
                .Where(x => x.VendorProfileId == vendorProfileId && x.IsPrimary)
                .OrderBy(x => x.Id)
                .FirstOrDefaultAsync(cancellationToken);

        public async Task<bool> UpsertBankAsync(
            long vendorProfileId,
            UpdateVendorBankDetailsRequest request,
            CancellationToken cancellationToken = default)
        {
            // Same ordering as GetPrimaryBankAsync, so the row that is updated is the row that is shown.
            var account = await _context.VendorBankAccounts
                .Where(x => x.VendorProfileId == vendorProfileId && x.IsPrimary)
                .OrderBy(x => x.Id)
                .FirstOrDefaultAsync(cancellationToken);

            if (account == null)
            {
                account = new VendorBankAccount
                {
                    VendorProfileId = vendorProfileId,
                    AccountHolderName = request.AccountHolderName.Trim(),
                    BankName = request.BankName.Trim(),
                    BranchName = request.BranchName.Trim(),
                    AccountNumber = request.AccountNumber.Trim(),
                    IfscCode = request.IfscCode.Trim().ToUpperInvariant(),
                    IsPrimary = true,
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                };
                _context.VendorBankAccounts.Add(account);
            }
            else
            {
                account.AccountHolderName = request.AccountHolderName.Trim();
                account.BankName = request.BankName.Trim();
                account.BranchName = request.BranchName.Trim();
                account.AccountNumber = request.AccountNumber.Trim();
                account.IfscCode = request.IfscCode.Trim().ToUpperInvariant();
                account.UpdatedAt = DateTime.UtcNow;
            }

            await _context.SaveChangesAsync(cancellationToken);
            return true;
        }

        public async Task<bool> IsMobileInUseAsync(
            long userId,
            string mobile,
            CancellationToken cancellationToken = default)
        {
            long vendorId = await _context.Vendors
                .Where(x => x.UserId == userId)
                .Select(x => x.Id)
                .FirstOrDefaultAsync(cancellationToken);

            return await _context.Users.AnyAsync(
                       x => x.Mobile == mobile && x.Id != userId,
                       cancellationToken)
                   || await _context.VendorProfiles.AnyAsync(
                       x => x.Mobile == mobile && (x.VendorId == null || x.VendorId != vendorId),
                       cancellationToken);
        }

        public Task<bool> HasRecentMobileChangeOtpAsync(
            long userId,
            DateTime sinceUtc,
            CancellationToken cancellationToken = default)
        {
            string purpose = $"VendorMobileChange:{userId}";
            return _context.UserOtps.AnyAsync(
                x => x.Purpose == purpose && x.CreatedAt >= sinceUtc,
                cancellationToken);
        }

        public async Task<bool> UpdateMobileWithHistoryAsync(
            long userId,
            string mobile,
            CancellationToken cancellationToken = default)
        {
            var user = await _context.Users.FirstOrDefaultAsync(
                x => x.Id == userId && x.Role == UserRole.Vendor,
                cancellationToken);
            var vendor = await _context.Vendors.FirstOrDefaultAsync(
                x => x.UserId == userId,
                cancellationToken);
            if (user == null || vendor == null)
            {
                return false;
            }

            var profile = await _context.VendorProfiles.FirstOrDefaultAsync(
                x => x.VendorId == vendor.Id,
                cancellationToken);
            if (profile == null || user.Mobile == mobile)
            {
                return false;
            }

            var now = DateTime.UtcNow;
            _context.UserMobileHistories.Add(new UserMobileHistory
            {
                UserId = userId,
                OldMobile = user.Mobile,
                NewMobile = mobile,
                OldMobileStatus = "Inactive",
                NewMobileStatus = "Active",
                ChangedAt = now
            });

            user.Mobile = mobile;
            user.UpdatedAt = now;
            profile.Mobile = mobile;
            profile.UpdatedAt = now;

            await _context.SaveChangesAsync(cancellationToken);
            return true;
        }
    }
}
