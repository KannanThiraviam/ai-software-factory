# NestJS (Node.js / TypeScript)

Load with the shared rules in `agent.md`. Examples target NestJS 12 (npm latest 12.6.3 on 2026-12-06) on Node.js 26 LTS. They also apply to NestJS 11 unless noted.

NestJS 12 facts that change setup:
- Core packages are ESM-only. A CommonJS app keeps working through `require(esm)`.
- New ESM projects default to Vitest. Jest needs Node 24.9+ to load the v12 ESM packages.
- Runtime needs Node 20.19+ or 22.12+. The `nest` CLI needs 22.22.3+, 24.15+, or 26+.
- `ValidationPipe` with class-validator is still supported. `StandardSchemaValidationPipe` (Zod, Valibot) is new.

## Bootstrap

```typescript
// configure-app.ts: no side effects at import, so main.ts and the e2e tests share it
import { HttpStatus, UnprocessableEntityException, ValidationPipe } from "@nestjs/common";
import { HttpAdapterHost } from "@nestjs/core";
import type { NestExpressApplication } from "@nestjs/platform-express";
import helmet from "helmet";
import { ProblemDetailsFilter } from "./common/problem-details.filter.js";
import { flattenValidationErrors } from "./common/flatten-validation-errors.js";

export function configureApp(app: NestExpressApplication): void {
app.useBodyParser("json", { limit: "1mb" });   // here, not in main.ts, so tests get the same limit
app.setGlobalPrefix("api/v1");
app.use(helmet());
app.enableCors({ origin: ["https://app.example.com"], credentials: true });  // explicit origins only
app.useGlobalPipes(new ValidationPipe({
  whitelist: true,               // strip properties without decorators
  forbidNonWhitelisted: true,    // ...and reject the request if any were sent (API3, mass assignment)
  transform: true,               // DTO class instances, typed params
  errorHttpStatusCode: HttpStatus.UNPROCESSABLE_ENTITY,   // 422, matching the shared status table
  // Public errors carry property paths and constraint names only, never message text,
  // because custom validator messages can interpolate the submitted $value.
  exceptionFactory: (errors) => new UnprocessableEntityException({ errors: flattenValidationErrors(errors) }),
}));
app.useGlobalFilters(new ProblemDetailsFilter(app.get(HttpAdapterHost)));
app.enableShutdownHooks();
}

// main.ts
import { NestFactory } from "@nestjs/core";
import type { NestExpressApplication } from "@nestjs/platform-express";
import { AppModule } from "./app.module.js";
import { configureApp } from "./configure-app.js";

const app = await NestFactory.create<NestExpressApplication>(AppModule);
configureApp(app);
await app.listen(process.env.PORT ?? 3000);
```

Body limits (API4): the Express adapter's JSON limit defaults to 100 kB, and `configureApp` sets it explicitly so production and tests match. On the Fastify adapter, set `bodyLimit` in the adapter options instead. Test a request just under and just over the limit. For uploads, use `FileInterceptor("file", { limits: { fileSize: 10 * 1024 * 1024 } })`, then validate the content as described in `agent.md`.

Serve Swagger (`@nestjs/swagger`) only outside production, or behind authentication (API9).

## Controller with authentication, roles, and tenant scope

```typescript
// orders.controller.ts
// ParseUUIDPipe answers 400 by default; align it with the 422 contract used for other invalid input
const UUID = new ParseUUIDPipe({ errorHttpStatusCode: HttpStatus.UNPROCESSABLE_ENTITY });

@Controller("orders")
@UseGuards(JwtAuthGuard, RolesGuard)          // authentication, then function-level authorization
export class OrdersController {
  constructor(private readonly orders: OrdersService) {}

  @Get(":id")
  @Roles("order-viewer")
  findOne(@Param("id", UUID) id: string, @CurrentUser() caller: Caller): Promise<OrderResponse> {
    return this.orders.findForTenant(id, caller.tenantId);
  }

  @Patch(":id")
  @Roles("order-editor")
  update(
    @Param("id", UUID) id: string,
    @Body() dto: UpdateOrderDto,
    @CurrentUser() caller: Caller,
  ): Promise<OrderResponse> {
    return this.orders.updateForTenant(id, caller.tenantId, dto);
  }
}

// current-user.decorator.ts: tenant comes from the verified token, never from the request body or query
export const CurrentUser = createParamDecorator((_: unknown, ctx: ExecutionContext): Caller => {
  const user = ctx.switchToHttp().getRequest().user;
  // A signed token without a tenant claim must never reach the service: with Prisma, an
  // undefined tenantId is dropped from `where`, turning a scoped write into an ID-only write.
  if (typeof user?.tenantId !== "string" || user.tenantId.length === 0) throw new UnauthorizedException();
  return user;
});
```

Register `JwtAuthGuard` globally (`APP_GUARD`) with an explicit `@Public()` decorator for open routes, so a new controller is deny-by-default (API2).

## DTOs: input lists only editable fields

```typescript
// update-order.dto.ts
export class AddressDto {
  @IsString() @MaxLength(200) line1!: string;
  @IsString() @MaxLength(100) city!: string;
  @IsISO31661Alpha2() country!: string;
}

export class UpdateOrderDto {
  // @IsOptional() would also skip null; validate whenever the key is present, so null is rejected
  @ValidateIf((_, v) => v !== undefined) @IsString() @MaxLength(2000) notes?: string;
  // @IsObject() rejects null and arrays; @ValidateNested() then validates the single object
  @ValidateIf((_, v) => v !== undefined) @IsObject() @ValidateNested() @Type(() => AddressDto)
  shippingAddress?: AddressDto;
  // No status, total, tenantId, or customerId: forbidNonWhitelisted rejects them.
}

// order.response.ts: output lists only fields the caller may see.
// With excludeExtraneousValues, nested classes need their own @Expose() fields.
export class AddressResponse {
  @Expose() line1!: string;
  @Expose() city!: string;
  @Expose() country!: string;
}

export class OrderResponse {
  @Expose() id!: string;
  @Expose() status!: string;
  @Expose() notes!: string | null;
  @Expose() @Type(() => AddressResponse) shippingAddress!: AddressResponse;
  static from(order: Order): OrderResponse {
    return plainToInstance(OrderResponse, order, { excludeExtraneousValues: true });
  }
}
```

## Service: scope every lookup, apply fields explicitly

```typescript
// orders.service.ts (TypeORM)
@Injectable()
export class OrdersService {
  constructor(@InjectRepository(Order) private readonly repo: Repository<Order>) {}

  async findForTenant(id: string, tenantId: string): Promise<OrderResponse> {
    const order = await this.repo.findOneBy({ id, tenantId });   // id AND tenant in one query (API1)
    if (!order) throw new NotFoundException();                    // same 404 for missing and foreign
    return OrderResponse.from(order);
  }

  async updateForTenant(id: string, tenantId: string, dto: UpdateOrderDto): Promise<OrderResponse> {
    // Build the patch from named fields only. Never Object.assign(entity, body) or repo.merge(entity, body).
    const patch: Partial<Order> = {};
    if (dto.notes !== undefined) patch.notes = dto.notes;
    if (dto.shippingAddress !== undefined) patch.shippingAddress = { ...dto.shippingAddress };
    // An empty PATCH is a client error, not a 500 from the ORM (TypeORM rejects updates with no values)
    if (Object.keys(patch).length === 0) {
      // pointer "" = the whole document (RFC 6901)
      throw new UnprocessableEntityException({ errors: [{ pointer: "", code: "noEditableFields" }] });
    }
    // One UPDATE whose WHERE carries the tenant: no read-then-save window, and only supplied columns change.
    const result = await this.repo.update({ id, tenantId }, patch);
    if (!result.affected) throw new NotFoundException();
    return this.findForTenant(id, tenantId);
  }
}
```

If the API promises optimistic concurrency, add a `version` column, require `If-Match`, include `version` in the `WHERE`, and return 412 when no row matches.

With Prisma, the same rules apply. Read with `prisma.order.findFirst({ where: { id, tenantId } })`. Write with `prisma.order.update({ where: { id, tenantId }, data: patch })`. Prisma 5+ accepts extra non-unique filters alongside the unique `id`, and throws `P2025` when no row matches: map that to 404. On older Prisma, use `updateMany` with the same `where` and treat `count === 0` as 404. With Mongoose, follow the MongoDB rules in database-specialist (`sanitizeFilter`, no client-supplied operators).

## Problem Details filter (works on the Express and Fastify adapters)

```typescript
// problem-details.filter.ts
@Catch()
export class ProblemDetailsFilter implements ExceptionFilter {
  constructor(private readonly adapterHost: HttpAdapterHost) {}

  catch(exception: unknown, host: ArgumentsHost): void {
    const { httpAdapter } = this.adapterHost;
    const ctx = host.switchToHttp();
    const req = ctx.getRequest();
    const res = ctx.getResponse();
    const status = exception instanceof HttpException ? exception.getStatus() : 500;
    const body: Record<string, unknown> = {
      type: "about:blank",
      title: TITLES[status] ?? (status >= 500 ? "Internal Server Error" : "Request failed"),  // stable public text
      status,
      instance: String(httpAdapter.getRequestUrl(req)).split("?")[0],   // never echo query strings
      request_id: req.id,             // Fastify sets req.id; on Express assign one in middleware (e.g. nestjs-pino genReqId)
    };
    if (exception instanceof HttpException && status === 422) {
      const r = exception.getResponse() as { errors?: unknown };
      if (Array.isArray(r.errors)) body.errors = r.errors;   // [{ pointer, code }] from exceptionFactory
    }
    if (status >= 500) {
      // Log the error class and request id; full details go to an access-controlled error tracker
      this.logger.error({ request_id: req.id, error: exception instanceof Error ? exception.name : "unknown" });
    }
    httpAdapter.setHeader(res, "Content-Type", "application/problem+json");
    httpAdapter.reply(res, body, status);
  }

  private readonly logger = new Logger(ProblemDetailsFilter.name);
}

// flatten-validation-errors.ts: { pointer: "/shippingAddress/city", code: "isString" }
// RFC 6901: escape "~" as "~0" and "/" as "~1" in each segment.
const seg = (s: string) => s.replace(/~/g, "~0").replace(/\//g, "~1");

export function flattenValidationErrors(errors: ValidationError[], parent = ""): { pointer: string; code: string }[] {
  return errors.flatMap((e) => {
    const path = `${parent}/${seg(String(e.property))}`;
    return [
      ...Object.keys(e.constraints ?? {}).map((code) => ({ pointer: path, code })),
      ...flattenValidationErrors(e.children ?? [], path),
    ];
  });
}

const TITLES: Record<number, string> = {
  400: "Malformed request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
  409: "Conflict", 412: "Precondition Failed", 413: "Payload Too Large",
  422: "Request validation failed", 429: "Too Many Requests",
};
```

Headers set before the exception (such as `Retry-After` from `ThrottlerGuard`) stay on the response. Malformed JSON is rejected by the body parser with 400.

## Rate limiting (API4, API6)

```typescript
// app.module.ts: @nestjs/throttler v6; ttl is in milliseconds
@Module({
  imports: [ThrottlerModule.forRoot({ throttlers: [{ name: "default", ttl: 60_000, limit: 100 }] })],
  providers: [{ provide: APP_GUARD, useClass: ThrottlerGuard }],   // without the guard, nothing is enforced
})
export class AppModule {}

// login route: tighter limit
@Throttle({ default: { limit: 5, ttl: 60_000 } })
@Post("auth/login")
```

Test that the sixth login from the same client within a minute returns 429 with `Retry-After`. Behind a proxy, trust only the actual ingress hops (for example Express `app.set("trust proxy", 1)` for one load balancer), so the throttler sees the client IP. Trusting all hops lets clients spoof `X-Forwarded-For`. For more than one instance, use a shared storage (Redis/Valkey) so limits aren't per-pod.

## Tests

Use `Test.createTestingModule` with the real guards and a test JWT signer, and call `configureApp(app)` from `configure-app.ts` so the test app has the production pipes and filters. Then drive HTTP with `supertest`, and run under Vitest (the NestJS 12 default) or Jest on Node 24.9+:

```typescript
it("returns 404 for another tenant's order and leaves it unchanged", async () => {
  const token = await signTestJwt({ sub: "u-b", tenantId: "tenant-b", roles: ["order-editor"] });
  await request(app.getHttpServer())
    .patch(`/api/v1/orders/${orderOfTenantA.id}`)
    .set("Authorization", `Bearer ${token}`)
    .send({ notes: "x" })
    .expect(404)
    .expect("Content-Type", /application\/problem\+json/);
  expect((await repo.findOneByOrFail({ id: orderOfTenantA.id })).notes).toBe(orderOfTenantA.notes);
});

it("rejects an invalid UUID with 422", () =>
  request(app.getHttpServer()).get("/api/v1/orders/not-a-uuid")
    .set("Authorization", `Bearer ${tokenA}`).expect(422));

it.each([null, [], [{ line1: "x", city: "y", country: "DE" }]])("rejects shippingAddress=%j", (bad) =>
  request(app.getHttpServer()).patch(`/api/v1/orders/${orderOfTenantA.id}`)
    .set("Authorization", `Bearer ${tokenA}`).send({ shippingAddress: bad }).expect(422));

it("rejects an empty PATCH", () =>
  request(app.getHttpServer()).patch(`/api/v1/orders/${orderOfTenantA.id}`)
    .set("Authorization", `Bearer ${tokenA}`).send({}).expect(422));

it("updates the address and returns it", async () => {
  const address = { line1: "1 Main St", city: "Berlin", country: "DE" };
  const res = await request(app.getHttpServer()).patch(`/api/v1/orders/${orderOfTenantA.id}`)
    .set("Authorization", `Bearer ${tokenA}`).send({ shippingAddress: address }).expect(200);
  expect(res.body.shippingAddress).toEqual(address);
});

it("rejects a signed token without a tenant claim and leaves the row unchanged", async () => {
  const noTenant = await signTestJwt({ sub: "u-x", roles: ["order-editor"] });   // tenantId absent
  await request(app.getHttpServer()).patch(`/api/v1/orders/${orderOfTenantA.id}`)
    .set("Authorization", `Bearer ${noTenant}`).send({ notes: "x" }).expect(401);
  expect((await repo.findOneByOrFail({ id: orderOfTenantA.id })).notes).toBe(orderOfTenantA.notes);
});

it("rejects privileged fields", async () => {
  await request(app.getHttpServer())
    .patch(`/api/v1/orders/${orderOfTenantA.id}`)
    .set("Authorization", `Bearer ${tokenA}`)
    .send({ notes: "ok", status: "PAID", tenantId: "tenant-b" })
    .expect(422);
});
```
