using FluentValidation;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Validators
{
    public sealed class RejectIncomingOrderRequestValidator : AbstractValidator<RejectIncomingOrderRequestDto>
    {
        public RejectIncomingOrderRequestValidator()
        {
            RuleFor(x => x.RejectionReason)
                .Cascade(CascadeMode.Stop)
                .NotEmpty().WithMessage("Rejection reason is required.")
                .Must(r => !string.IsNullOrWhiteSpace(r) && r.Trim().Length >= 3)
                .WithMessage("Rejection reason must be at least 3 characters.")
                .MaximumLength(500).WithMessage("Rejection reason cannot exceed 500 characters.");
        }
    }
}
