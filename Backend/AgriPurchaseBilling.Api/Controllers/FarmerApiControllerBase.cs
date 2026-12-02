using System.Linq;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Shared base controller for Farmer portal endpoints providing unified user ID resolution.
    /// </summary>
    public abstract class FarmerApiControllerBase : ControllerBase
    {
        protected long ResolveUserId(long? explicitUserId = null, bool allowExplicitUserId = true)
        {
            if (allowExplicitUserId && explicitUserId.HasValue && explicitUserId.Value > 0)
            {
                return explicitUserId.Value;
            }

            var claim = User.FindFirst(ClaimTypes.NameIdentifier) ??
                        User.FindFirst("id") ??
                        User.FindFirst("userId") ??
                        User.FindFirst("UserId") ??
                        User.FindFirst("sub");

            if (claim != null && long.TryParse(claim.Value, out long parsedId) && parsedId > 0)
            {
                return parsedId;
            }

            if (allowExplicitUserId &&
                Request.Headers.TryGetValue("X-User-Id", out var hVal) &&
                long.TryParse(hVal.FirstOrDefault(), out long headerUserId) &&
                headerUserId > 0)
            {
                return headerUserId;
            }

            return 0;
        }
    }
}
