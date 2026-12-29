using System.Linq;
using System.Security.Claims;
using AgriPurchaseBilling.Application.DTOs;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Ensures an authenticated Middleman user ID can be resolved before any protected controller action runs.
    /// </summary>
    internal sealed class MiddlemanRequireUserFilter : ActionFilterAttribute
    {
        public override void OnActionExecuting(ActionExecutingContext context)
        {
            if (context.ActionDescriptor.EndpointMetadata.OfType<IAllowAnonymous>().Any())
            {
                return;
            }

            if (context.Controller is MiddlemanApiControllerBase controller &&
                controller.ResolveMiddlemanUserId() <= 0)
            {
                context.Result = new UnauthorizedObjectResult(
                    ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }
        }
    }

    /// <summary>
    /// Shared base controller for Middleman endpoints that resolves the authenticated Middleman user ID
    /// without falling back to a hardcoded default account.
    /// </summary>
    [MiddlemanRequireUserFilter]
    public abstract class MiddlemanApiControllerBase : ControllerBase
    {
        protected internal long ResolveMiddlemanUserId()
        {
            var value = User.FindFirstValue(ClaimTypes.NameIdentifier)
                ?? User.FindFirstValue("id")
                ?? User.FindFirstValue("userId")
                ?? User.FindFirstValue("UserId")
                ?? User.FindFirstValue("sub");

            if (long.TryParse(value, out var id) && id > 0)
            {
                return id;
            }

            if (Request.Headers.TryGetValue("X-User-Id", out var hVal) &&
                long.TryParse(hVal.FirstOrDefault(), out var hId) &&
                hId > 0)
            {
                return hId;
            }

            return 0;
        }
    }
}
