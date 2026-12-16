"""The Part IV quotation workflow and its inherited policy records."""

from datetime import datetime, timedelta, timezone
from uuid import uuid4
from zoneinfo import ZoneInfo

from sqlalchemy import CheckConstraint, ForeignKey, Integer, Text, or_, select, text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from db import Base
from pipeline import PlanPublication

PLAN_ID = "PLAN_AH"
POLICY_KIND = "AH"
CURRENCY = "USD"
RATE_VERSION = "DEMO-AH-RATE-1"
TERMS_VERSION = "DEMO-AH-TERMS-1"
TERMS_TEXT = (
    "This classroom offer uses synthetic rates. The amount shown is the annual "
    "premium for the selected benefits. Acceptance issues a simulated policy "
    "without collecting payment."
)
BASE_ANNUAL_CENTS = 76800
RIDER_ANNUAL_CENTS = {"R_DEP": 4800, "R_SPEC": 9600}
BENEFIT_CODES = {
    None: ("BASE", "BASE-ANNUAL"),
    "R_DEP": ("DEPENDENT", "DEP-ANNUAL"),
    "R_SPEC": ("SPECIFIED_DISEASE", "DREAD-ANNUAL"),
}
QUOTE_VALIDITY = timedelta(days=1)
OWNER_ID = "CUS_OWNER"
PAYER_ID = "CUS_TRUST"
COVERED_ID = "CUS_SON"
SALE_STATE = "CA"
PLAN_ZONE = ZoneInfo("America/Los_Angeles")
COMPANY_CODE = "CO_W"
SELLING_CONTRACT_ID = "MC_A"
GEOGRAPHY_ID = "GEO_A"


# The inherited tables are mapped only where this workflow uses them.
class ProductPlan(Base):
    __tablename__ = "ProductPlan"
    plan_id: Mapped[str] = mapped_column(Text, primary_key=True)
    series_id: Mapped[str] = mapped_column(Text)
    plan_name: Mapped[str] = mapped_column(Text)


class ProductSeries(Base):
    __tablename__ = "ProductSeries"
    series_id: Mapped[str] = mapped_column(Text, primary_key=True)
    line_of_business: Mapped[str] = mapped_column(Text)


class ProductRider(Base):
    __tablename__ = "ProductRider"
    rider_id: Mapped[str] = mapped_column(Text, primary_key=True)
    plan_id: Mapped[str] = mapped_column(Text)
    rider_name: Mapped[str] = mapped_column(Text)


class Customer(Base):
    __tablename__ = "Customer"
    customer_id: Mapped[str] = mapped_column(Text, primary_key=True)
    customer_type: Mapped[str] = mapped_column(Text)
    start_date: Mapped[str | None] = mapped_column(Text)
    end_date: Mapped[str | None] = mapped_column(Text)


class ManagerContract(Base):
    __tablename__ = "ManagerContract"
    manager_contract_id: Mapped[str] = mapped_column(Text, primary_key=True)


class AssociateGeography(Base):
    __tablename__ = "AssociateGeography"
    assignment_id: Mapped[str] = mapped_column(Text, primary_key=True)


class RoleType(Base):
    __tablename__ = "RoleType"
    role_id: Mapped[str] = mapped_column(Text, primary_key=True)
    domain: Mapped[str] = mapped_column(Text)
    role_code: Mapped[str] = mapped_column(Text)


class Contract(Base):
    __tablename__ = "Contract"
    contract_id: Mapped[str] = mapped_column(Text, primary_key=True)
    contract_number: Mapped[str] = mapped_column(Text)
    plan_id: Mapped[str] = mapped_column(Text)
    individual_company_code: Mapped[str | None] = mapped_column(Text)
    policy_kind: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(Text)
    issue_date: Mapped[str] = mapped_column(Text)
    billing_method: Mapped[str] = mapped_column(Text)
    in_force_flag: Mapped[int | None] = mapped_column(Integer)


class PolicyDetail(Base):
    __tablename__ = "PolicyDetail"
    contract_id: Mapped[str] = mapped_column(Text, primary_key=True)
    kind: Mapped[str] = mapped_column(Text)


class ContractParty(Base):
    __tablename__ = "ContractParty"
    party_id: Mapped[str] = mapped_column(Text, primary_key=True)
    contract_id: Mapped[str] = mapped_column(Text)
    customer_id: Mapped[str] = mapped_column(Text)
    role_id: Mapped[str] = mapped_column(Text)
    valid_from: Mapped[str] = mapped_column(Text)


class ContractBenefit(Base):
    __tablename__ = "ContractBenefit"
    benefit_id: Mapped[str] = mapped_column(Text, primary_key=True)
    contract_id: Mapped[str] = mapped_column(Text)
    rider_id: Mapped[str | None] = mapped_column(Text)
    benefit_kind: Mapped[str] = mapped_column(Text)
    description: Mapped[str] = mapped_column(Text)
    valid_from: Mapped[str] = mapped_column(Text)
    valid_to: Mapped[str | None] = mapped_column(Text)


class BenefitDetail(Base):
    __tablename__ = "BenefitDetail"
    benefit_id: Mapped[str] = mapped_column(Text, primary_key=True)
    kind: Mapped[str] = mapped_column(Text)


class BenefitParty(Base):
    __tablename__ = "BenefitParty"
    benefit_party_id: Mapped[str] = mapped_column(Text, primary_key=True)
    benefit_id: Mapped[str] = mapped_column(Text)
    customer_id: Mapped[str] = mapped_column(Text)
    party_role: Mapped[str] = mapped_column(Text)
    valid_from: Mapped[str] = mapped_column(Text)
    valid_to: Mapped[str | None] = mapped_column(Text)


class ContractPremium(Base):
    __tablename__ = "ContractPremium"
    premium_id: Mapped[str] = mapped_column(Text, primary_key=True)
    benefit_id: Mapped[str] = mapped_column(Text)
    premium_code: Mapped[str] = mapped_column(Text)
    sale_state_code: Mapped[str] = mapped_column(Text)
    geography_assignment_id: Mapped[str] = mapped_column(Text)
    annualized_amount: Mapped[str] = mapped_column(Text)
    app_signed_on: Mapped[str] = mapped_column(Text)
    processed_on: Mapped[str] = mapped_column(Text)
    selling_contract_id: Mapped[str] = mapped_column(Text)


class PremiumDetail(Base):
    __tablename__ = "PremiumDetail"
    premium_id: Mapped[str] = mapped_column(Text, primary_key=True)
    kind: Mapped[str] = mapped_column(Text)


class PolicyEvent(Base):
    __tablename__ = "PolicyEvent"
    event_id: Mapped[str] = mapped_column(Text, primary_key=True)
    contract_id: Mapped[str] = mapped_column(Text)
    event_date: Mapped[str] = mapped_column(Text)
    event_kind: Mapped[str] = mapped_column(Text)


class Quote(Base):
    __tablename__ = "P4Quote"
    __table_args__ = (
        CheckConstraint("currency = 'USD'", name="ck_p4_quote_currency"),
        CheckConstraint(
            "base_annual_cents > 0 AND annual_total_cents >= base_annual_cents",
            name="ck_p4_quote_amount",
        ),
        CheckConstraint("created_at < expires_at", name="ck_p4_quote_window"),
        CheckConstraint(
            "(status = 'OFFERED' AND contract_id IS NULL AND accepted_at IS NULL) OR "
            "(status = 'ISSUED' AND contract_id IS NOT NULL AND accepted_at IS NOT NULL "
            "AND accepted_at >= created_at AND accepted_at < expires_at)",
            name="ck_p4_quote_state",
        ),
        {"sqlite_strict": True},
    )
    quote_id: Mapped[str] = mapped_column(Text, primary_key=True)
    request_id: Mapped[str] = mapped_column(Text, unique=True)
    replaced_by: Mapped[str | None] = mapped_column(Text, ForeignKey("P4Quote.quote_id"))
    plan_id: Mapped[str] = mapped_column(Text, ForeignKey("ProductPlan.plan_id"))
    plan_name: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(Text)
    currency: Mapped[str] = mapped_column(Text)
    base_annual_cents: Mapped[int] = mapped_column(Integer)
    annual_total_cents: Mapped[int] = mapped_column(Integer)
    rate_version: Mapped[str] = mapped_column(Text)
    terms_version: Mapped[str] = mapped_column(Text)
    terms_text: Mapped[str] = mapped_column(Text)
    created_at: Mapped[str] = mapped_column(Text)
    expires_at: Mapped[str] = mapped_column(Text)
    accepted_at: Mapped[str | None] = mapped_column(Text)
    publication_id: Mapped[str] = mapped_column(Text, ForeignKey(PlanPublication.publication_id))
    owner_id: Mapped[str] = mapped_column(Text, ForeignKey("Customer.customer_id"))
    payer_id: Mapped[str] = mapped_column(Text, ForeignKey("Customer.customer_id"))
    covered_id: Mapped[str] = mapped_column(Text, ForeignKey("Customer.customer_id"))
    sale_state_code: Mapped[str] = mapped_column(Text)
    company_code: Mapped[str] = mapped_column(Text)
    selling_contract_id: Mapped[str] = mapped_column(
        Text, ForeignKey("ManagerContract.manager_contract_id")
    )
    geography_id: Mapped[str] = mapped_column(
        Text, ForeignKey("AssociateGeography.assignment_id")
    )
    contract_id: Mapped[str | None] = mapped_column(
        Text, ForeignKey("Contract.contract_id"), unique=True
    )
    riders: Mapped[list["QuoteRider"]] = relationship(
        cascade="all, delete-orphan", lazy="selectin", order_by="QuoteRider.rider_id"
    )


class QuoteRider(Base):
    __tablename__ = "P4QuoteRider"
    __table_args__ = (
        CheckConstraint("annual_cents >= 0", name="ck_p4_rider_amount"),
        {"sqlite_strict": True},
    )
    quote_id: Mapped[str] = mapped_column(
        Text, ForeignKey("P4Quote.quote_id"), primary_key=True
    )
    rider_id: Mapped[str] = mapped_column(
        Text, ForeignKey("ProductRider.rider_id"), primary_key=True
    )
    name: Mapped[str] = mapped_column(Text)
    annual_cents: Mapped[int] = mapped_column(Integer)


def _utcnow():
    return datetime.now(timezone.utc).replace(microsecond=0)


def _require_identifier(value, label):
    if (
        not isinstance(value, str)
        or not value
        or len(value) > 128
        or not value.isprintable()
        or any(char.isspace() for char in value)
    ):
        raise ValueError(f"A valid {label} is required.")


def _plan_and_riders(session):
    plan = session.get(ProductPlan, PLAN_ID)
    series = session.get(ProductSeries, plan.series_id) if plan else None
    if series is None or series.line_of_business != POLICY_KIND:
        raise ValueError("The Example Health plan is unavailable.")
    riders = session.scalars(
        select(ProductRider)
        .where(ProductRider.plan_id == plan.plan_id, ProductRider.rider_id.in_(RIDER_ANNUAL_CENTS))
        .order_by(ProductRider.rider_id)
    ).all()
    riders_by_id = {rider.rider_id: rider for rider in riders}
    if riders_by_id.keys() != RIDER_ANNUAL_CENTS.keys():
        raise ValueError("The Example Health riders are unavailable.")
    return plan, riders_by_id


def _validate_sale(session, quote, issue_date):
    parties = {quote.owner_id: "PERSON", quote.payer_id: "TRUST", quote.covered_id: "PERSON"}
    if len(parties) != 3:
        raise ValueError("The demo requires distinct owner, payer and covered parties.")

    eligible = select(Customer.customer_id, Customer.customer_type).where(
        Customer.customer_id.in_(parties),
        or_(Customer.start_date.is_(None), Customer.start_date <= issue_date),
        or_(Customer.end_date.is_(None), Customer.end_date > issue_date),
    )
    if dict(session.execute(eligible).all()) != parties:
        raise ValueError("An insurance party is ineligible on the issue date.")

    # The license covers its expiration date. Contract end dates are exclusive.
    seller = session.scalar(text("""
        SELECT 1
        FROM ManagerContract m
        JOIN WritingNumber w ON w.writing_number_id = m.writing_number_id
        JOIN AssociateGeography g ON g.associate_id = w.associate_id AND g.org_unit_id = m.org_unit_id
        JOIN LicenseWritingNumber a ON a.writing_number_id = w.writing_number_id
        JOIN License l ON l.license_id = a.license_id AND l.associate_id = w.associate_id
        WHERE m.manager_contract_id = :seller AND m.contract_type = 'SELLER'
          AND w.company_code = :company AND w.status = 'ACTIVE'
          AND g.assignment_id = :geography
          AND l.state_code = :state AND l.line_of_business = :kind
          AND :day BETWEEN l.issued_on AND l.expires_on
          AND m.valid_from <= :day AND (m.valid_to IS NULL OR :day < m.valid_to)
          AND g.valid_from <= :day AND (g.valid_to IS NULL OR :day < g.valid_to)
          AND a.valid_from <= :day AND (a.valid_to IS NULL OR :day < a.valid_to)
          AND w.issued_on <= :day AND (w.termination_date IS NULL OR :day < w.termination_date)
        LIMIT 1
    """), {
        "seller": quote.selling_contract_id, "company": quote.company_code,
        "geography": quote.geography_id, "state": quote.sale_state_code,
        "kind": POLICY_KIND, "day": issue_date,
    })
    if not seller:
        raise ValueError("The seller lacks active writing authority for this plan and state.")

    query = select(RoleType.role_code, RoleType.role_id).where(
        RoleType.domain == "CONTRACT_PARTY", RoleType.role_code.in_(("OWNER", "PAYER"))
    )
    roles = dict(session.execute(query).all())
    if roles.keys() != {"OWNER", "PAYER"}:
        raise ValueError("The policy party roles are unavailable.")
    return roles


def seed(session):
    # create_all leaves existing demo databases unchanged.
    if not session.scalar(text("SELECT 1 FROM pragma_table_info('P4Quote') WHERE name='replaced_by'")):
        session.execute(text("ALTER TABLE P4Quote ADD COLUMN replaced_by TEXT REFERENCES P4Quote(quote_id)"))
    _plan_and_riders(session)


def catalog(session):
    plan, riders = _plan_and_riders(session)
    return {
        "plan_id": plan.plan_id,
        "plan_name": plan.plan_name,
        "currency": CURRENCY,
        "base_annual_cents": BASE_ANNUAL_CENTS,
        "rate_version": RATE_VERSION,
        "riders": [
            {"rider_id": rider_id, "name": rider.rider_name, "annual_cents": RIDER_ANNUAL_CENTS[rider_id]}
            for rider_id, rider in riders.items()
        ],
    }


def _rider_records(quote):
    return [
        {"rider_id": rider.rider_id, "name": rider.name, "annual_cents": rider.annual_cents}
        for rider in quote.riders
    ]


def _quote_status(quote, now):
    if quote.replaced_by:
        return "REPLACED"
    if quote.status == "OFFERED" and now >= datetime.fromisoformat(quote.expires_at):
        return "EXPIRED"
    return quote.status


def _quote_record(quote, now):
    return {
        "quote_id": quote.quote_id,
        "request_id": quote.request_id,
        "plan_id": quote.plan_id,
        "plan_name": quote.plan_name,
        "status": _quote_status(quote, now),
        "replaced_by": quote.replaced_by,
        "currency": quote.currency,
        "base_annual_cents": quote.base_annual_cents,
        "annual_total_cents": quote.annual_total_cents,
        "rate_version": quote.rate_version,
        "terms_version": quote.terms_version,
        "terms_text": quote.terms_text,
        "created_at": quote.created_at,
        "expires_at": quote.expires_at,
        "accepted_at": quote.accepted_at,
        "publication_id": quote.publication_id,
        "riders": _rider_records(quote),
        "contract_id": quote.contract_id,
    }


def _find_quote(session, quote_id):
    _require_identifier(quote_id, "quote ID")
    quote = session.get(Quote, quote_id)
    if quote is None or quote.owner_id != OWNER_ID:
        raise ValueError("The quote was not found.")
    return quote


def get_quote(session, quote_id):
    return _quote_record(_find_quote(session, quote_id), _utcnow())


def create_quote(session, riders, request_id, publication_id, replaces=None):
    """Store an offer keyed by the request ID."""
    _require_identifier(request_id, "request ID")
    if not isinstance(riders, list) or any(
        not isinstance(rider_id, str) or rider_id not in RIDER_ANNUAL_CENTS for rider_id in riders
    ):
        raise ValueError("Select riders from the Example Health catalog.")
    rider_ids = sorted(set(riders))
    if len(rider_ids) != len(riders):
        raise ValueError("Select each rider at most once.")
    now = _utcnow()
    previous = session.scalar(select(Quote).where(Quote.request_id == request_id))
    if previous is not None:
        if rider_ids != [rider.rider_id for rider in previous.riders]:
            raise ValueError("This request ID belongs to a different rider selection.")
        return _quote_record(previous, now)
    old = _find_quote(session, replaces) if replaces is not None else None
    if old and _quote_status(old, now) != "OFFERED":
        raise ValueError("Only an open quote can be changed.")
    _require_identifier(publication_id, "publication ID")
    publication = select(PlanPublication.publication_id).where(
        PlanPublication.publication_id == publication_id, PlanPublication.plan_id == PLAN_ID
    )
    if not session.scalar(publication):
        raise ValueError("This edition is unavailable for the selected plan.")
    plan, available_riders = _plan_and_riders(session)
    selected = [
        QuoteRider(
            rider_id=rider_id,
            name=available_riders[rider_id].rider_name,
            annual_cents=RIDER_ANNUAL_CENTS[rider_id],
        )
        for rider_id in rider_ids
    ]
    quote = Quote(
        quote_id=f"Q-{uuid4().hex}",
        request_id=request_id,
        plan_id=plan.plan_id,
        plan_name=plan.plan_name,
        status="OFFERED",
        currency=CURRENCY,
        base_annual_cents=BASE_ANNUAL_CENTS,
        annual_total_cents=BASE_ANNUAL_CENTS + sum(rider.annual_cents for rider in selected),
        rate_version=RATE_VERSION,
        terms_version=TERMS_VERSION,
        terms_text=TERMS_TEXT,
        created_at=now.isoformat(),
        expires_at=(now + QUOTE_VALIDITY).isoformat(),
        publication_id=publication_id,
        owner_id=OWNER_ID,
        payer_id=PAYER_ID,
        covered_id=COVERED_ID,
        sale_state_code=SALE_STATE,
        company_code=COMPANY_CODE,
        selling_contract_id=SELLING_CONTRACT_ID,
        geography_id=GEOGRAPHY_ID,
        riders=selected,
    )
    _validate_sale(session, quote, now.astimezone(PLAN_ZONE).date().isoformat())
    session.add(quote)
    session.flush()
    if old:
        old.replaced_by = quote.quote_id
    return _quote_record(quote, now)


def _policy_record(contract, quote):
    return {
        "contract_id": contract.contract_id,
        "contract_number": contract.contract_number,
        "quote_id": quote.quote_id,
        "plan_id": contract.plan_id,
        "plan_name": quote.plan_name,
        "status": contract.status,
        "issue_date": contract.issue_date,
        "policy_kind": contract.policy_kind,
        "currency": quote.currency,
        "annual_total_cents": quote.annual_total_cents,
        "publication_id": quote.publication_id,
        "riders": _rider_records(quote),
    }


def _policy_query():
    return select(Contract, Quote).join(Quote, Quote.contract_id == Contract.contract_id)


def list_open_quotes(session):
    query = (
        select(Quote.quote_id, Quote.plan_name, Quote.annual_total_cents, Quote.expires_at)
        .where(Quote.owner_id == OWNER_ID, Quote.status == "OFFERED",
               Quote.replaced_by.is_(None), Quote.expires_at > _utcnow().isoformat())
        .order_by(Quote.created_at.desc(), Quote.quote_id)
    )
    return session.execute(query).mappings().all()


def list_policies(session):
    query = (
        select(Contract.contract_id, Contract.contract_number, Quote.plan_name,
               Contract.issue_date, Contract.status, Quote.annual_total_cents)
        .join(Quote, Quote.contract_id == Contract.contract_id)
        .where(Quote.owner_id == OWNER_ID)
        .order_by(Quote.accepted_at.desc(), Contract.contract_id)
    )
    return session.execute(query).mappings().all()


def get_policy(session, contract_id):
    _require_identifier(contract_id, "policy ID")
    query = _policy_query().where(Contract.contract_id == contract_id, Quote.owner_id == OWNER_ID)
    row = session.execute(query).one_or_none()
    if row is None:
        raise ValueError("The issued policy was not found.")
    return _policy_record(*row)


def _check_offer(quote, terms_version, annual_total_cents):
    if terms_version is not None and terms_version != quote.terms_version:
        raise ValueError("The terms have changed. Review the quote before accepting it.")
    if annual_total_cents is not None and (
        type(annual_total_cents) is not int or annual_total_cents != quote.annual_total_cents
    ):
        raise ValueError("The submitted amount does not match the quote.")
    quoted_total = quote.base_annual_cents + sum(rider.annual_cents for rider in quote.riders)
    if (
        quote.rate_version != RATE_VERSION
        or quote.terms_version != TERMS_VERSION
        or quote.terms_text != TERMS_TEXT
        or quote.currency != CURRENCY
        or quote.base_annual_cents != BASE_ANNUAL_CENTS
        or any(rider.annual_cents != RIDER_ANNUAL_CENTS.get(rider.rider_id) for rider in quote.riders)
        or quote.annual_total_cents != quoted_total
    ):
        raise ValueError("The quote's recorded rate or terms could not be verified.")


def _issue_policy(session, quote, issue_date, roles):
    suffix = quote.quote_id.removeprefix("Q-")
    contract_id = f"P4POL-{suffix}"
    contract = Contract(
        contract_id=contract_id,
        contract_number=f"P4-{suffix.upper()}",
        plan_id=quote.plan_id,
        individual_company_code=quote.company_code,
        policy_kind=POLICY_KIND,
        status="ACTIVE",
        issue_date=issue_date,
        billing_method="DIRECT",
        in_force_flag=1,
    )
    session.add(contract)
    session.flush()

    session.add(PolicyDetail(contract_id=contract_id, kind=contract.policy_kind))
    for role, customer_id in (("OWNER", quote.owner_id), ("PAYER", quote.payer_id)):
        session.add(ContractParty(
            party_id=f"{contract_id}-{role}",
            contract_id=contract_id,
            customer_id=customer_id,
            role_id=roles[role],
            valid_from=issue_date,
        ))
    covered_items = [(None, "Base health coverage", quote.base_annual_cents)] + [
        (rider.rider_id, rider.name, rider.annual_cents) for rider in quote.riders
    ]
    for rider_id, name, amount in covered_items:
        benefit_kind, premium_code = BENEFIT_CODES[rider_id]
        benefit_id = f"{contract_id}-{rider_id or 'BASE'}"
        session.add(ContractBenefit(
            benefit_id=benefit_id,
            contract_id=contract_id,
            rider_id=rider_id,
            benefit_kind=benefit_kind,
            description=name,
            valid_from=issue_date,
        ))
        session.flush()
        premium_id = f"{benefit_id}-PREMIUM"
        dollars, cents = divmod(amount, 100)
        session.add_all([
            BenefitDetail(benefit_id=benefit_id, kind=contract.policy_kind),
            BenefitParty(
                benefit_party_id=f"{benefit_id}-PARTY",
                benefit_id=benefit_id,
                customer_id=quote.covered_id,
                party_role="COVERED_PARTY",
                valid_from=issue_date,
            ),
            ContractPremium(
                premium_id=premium_id,
                benefit_id=benefit_id,
                premium_code=premium_code,
                sale_state_code=quote.sale_state_code,
                geography_assignment_id=quote.geography_id,
                annualized_amount=f"{dollars}.{cents:02d}",
                app_signed_on=issue_date,
                processed_on=issue_date,
                selling_contract_id=quote.selling_contract_id,
            ),
        ])
        session.flush()
        session.add(PremiumDetail(premium_id=premium_id, kind=contract.policy_kind))
    session.add(PolicyEvent(
        event_id=f"{contract_id}-ISSUED",
        contract_id=contract_id,
        event_date=issue_date,
        event_kind="ISSUED",
    ))
    return contract


def accept_quote(session, quote_id, *, terms_version=None, annual_total_cents=None):
    """Issue the policy once, within the caller's write transaction."""
    quote = _find_quote(session, quote_id)
    _check_offer(quote, terms_version, annual_total_cents)
    if quote.status == "ISSUED":
        return get_policy(session, quote.contract_id)
    now = _utcnow()
    if quote.replaced_by:
        raise ValueError("This quote was replaced. Open the new quote under My policies.")
    if _quote_status(quote, now) != "OFFERED":
        raise ValueError("The quote expired. Request a new quote to continue.")
    plan, available_riders = _plan_and_riders(session)
    if quote.plan_id != plan.plan_id or any(rider.rider_id not in available_riders for rider in quote.riders):
        raise ValueError("The quoted plan or rider is unavailable.")
    issue_date = now.astimezone(PLAN_ZONE).date().isoformat()
    roles = _validate_sale(session, quote, issue_date)
    contract = _issue_policy(session, quote, issue_date, roles)
    quote.status = "ISSUED"
    quote.accepted_at = now.isoformat()
    quote.contract_id = contract.contract_id
    session.flush()
    if session.execute(text("SELECT 1 FROM vCoreBusinessViolation LIMIT 1")).first():
        raise ValueError("The policy could not be issued because a database rule failed.")
    return _policy_record(contract, quote)
