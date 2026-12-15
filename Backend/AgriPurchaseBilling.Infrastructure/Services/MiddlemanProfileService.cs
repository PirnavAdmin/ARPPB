using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanProfileService : IMiddlemanProfileService
    {
        private readonly AppDbContext _context;

        public MiddlemanProfileService(AppDbContext context) => _context = context;

        public async Task<MiddlemanProfileDto?> GetByUserIdAsync(long userId, CancellationToken ct)
        {
            var profile = await _context.MiddlemanProfiles.AsNoTracking()
                .FirstOrDefaultAsync(x => x.UserId == userId, ct);
            return profile == null ? null : Map(profile);
        }

        public async Task<MiddlemanProfileDto?> GetByIdAsync(long profileId, CancellationToken ct)
        {
            var profile = await _context.MiddlemanProfiles.AsNoTracking()
                .FirstOrDefaultAsync(x => x.Id == profileId, ct);
            return profile == null ? null : Map(profile);
        }

        public async Task<MiddlemanProfileDto?> UpdateAsync(long profileId, long userId, UpdateMiddlemanProfileRequest request, CancellationToken ct)
        {
            var profile = await _context.MiddlemanProfiles
                .Include(x => x.User)
                .FirstOrDefaultAsync(x => x.Id == profileId && x.UserId == userId, ct);
            if (profile == null) return null;

            var now = DateTime.UtcNow;

            // Update Principal Place of Business fields
            profile.PremisesAddress = Clean(request.PremisesAddress);
            profile.VillageArea = Clean(request.VillageArea);
            profile.Mandal = Clean(request.Mandal);
            profile.District = Clean(request.District);
            profile.State = Clean(request.State);
            profile.PinCode = Clean(request.PinCode);
            profile.Country = Clean(request.Country)
                ?? (string.IsNullOrWhiteSpace(profile.Country) ? "India" : profile.Country);
            if (request.Latitude.HasValue && request.Longitude.HasValue)
            {
                profile.Latitude = Math.Round(request.Latitude.Value, 7, MidpointRounding.AwayFromZero);
                profile.Longitude = Math.Round(request.Longitude.Value, 7, MidpointRounding.AwayFromZero);
            }

            if (!request.LocationOnly)
            {
                profile.BusinessLogoUrl = Clean(request.BusinessLogoUrl);
                if (!string.IsNullOrWhiteSpace(request.RegisteredBusinessName))
                    profile.RegisteredBusinessName = request.RegisteredBusinessName.Trim();
                profile.RegistrationLicenseNo = Clean(request.RegistrationLicenseNo);
                profile.Gstin = Clean(request.Gstin)?.ToUpperInvariant();
                profile.AccountHolderName = Clean(request.AccountHolderName);
                profile.BankName = Clean(request.BankName);
                profile.AccountNumber = Clean(request.AccountNumber);
                profile.IfscCode = Clean(request.IfscCode)?.ToUpperInvariant();
                profile.BranchName = Clean(request.BranchName);

                if (!string.IsNullOrWhiteSpace(request.OwnerName))
                    profile.OwnerName = request.OwnerName.Trim();
                if (!string.IsNullOrWhiteSpace(request.Mobile))
                    profile.Mobile = request.Mobile.Trim();
                profile.Email = Clean(request.Email);

                profile.User.FullName = profile.OwnerName;
                profile.User.Mobile = profile.Mobile;
                profile.User.Email = profile.Email;
                profile.User.UpdatedAt = now;
            }

            profile.UpdatedAt = now;

            var middleman = await _context.Middleman
                .FirstOrDefaultAsync(x => x.UserId == userId, ct);
            if (middleman != null)
                middleman.UpdatedAt = now;

            await _context.SaveChangesAsync(ct);

            if (!request.LocationOnly)
            {
                await _context.Database.ExecuteSqlInterpolatedAsync(
                    $"CALL sp_Middleman_UpdateBusinessLogo({profile.Id}, {userId}, {profile.BusinessLogoUrl ?? string.Empty})",
                    ct);
            }

            return Map(profile);
        }

        private static string? Clean(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();

        private static MiddlemanProfileDto Map(MiddlemanProfile p) => new()
        {
            Id = p.Id,
            UserId = p.UserId,
            MiddlemanPortalId = p.MiddlemanPortalId,
            BusinessLogoUrl = p.BusinessLogoUrl,
            RegisteredBusinessName = p.RegisteredBusinessName ?? string.Empty,
            RegistrationLicenseNo = p.RegistrationLicenseNo,
            Gstin = p.Gstin,
            OwnerName = p.OwnerName,
            Mobile = p.Mobile,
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
            CreatedAt = p.CreatedAt,
            UpdatedAt = p.UpdatedAt
        };
    }
}
