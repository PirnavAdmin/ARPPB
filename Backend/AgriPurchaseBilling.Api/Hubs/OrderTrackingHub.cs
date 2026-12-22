using System.Security.Claims;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Api.Hubs
{
    [Authorize]
    public class OrderTrackingHub : Hub
    {
        private readonly AppDbContext _db;

        public OrderTrackingHub(AppDbContext db)
        {
            _db = db;
        }

        public static string GroupName(long orderId) => $"order-tracking-{orderId}";

        public async Task JoinOrderTracking(long orderId)
        {
            if (orderId <= 0)
            {
                throw new HubException("Invalid order ID.");
            }

            string? userIdClaim = Context.User?.FindFirst(ClaimTypes.NameIdentifier)?.Value
                ?? Context.User?.FindFirst("sub")?.Value
                ?? Context.User?.FindFirst("userId")?.Value;

            if (!long.TryParse(userIdClaim, out long userId) || userId <= 0)
            {
                throw new HubException("Unauthorized.");
            }

            bool isCustomerOwner = await _db.VpSales.AsNoTracking()
                .AnyAsync(s => s.Id == orderId && s.CustomerUserId == userId);

            bool isVendorOwner = false;
            if (!isCustomerOwner)
            {
                isVendorOwner = await _db.VpSales.AsNoTracking()
                    .Join(_db.Vendors.AsNoTracking(),
                        s => s.VendorId,
                        v => v.Id,
                        (s, v) => new { s.Id, v.UserId })
                    .AnyAsync(x => x.Id == orderId && x.UserId == userId);
            }

            if (!isCustomerOwner && !isVendorOwner)
            {
                throw new HubException("You are not authorized to track this order.");
            }

            await Groups.AddToGroupAsync(Context.ConnectionId, GroupName(orderId));
        }

        public async Task LeaveOrderTracking(long orderId)
        {
            if (orderId > 0)
            {
                await Groups.RemoveFromGroupAsync(Context.ConnectionId, GroupName(orderId));
            }
        }
    }
}

