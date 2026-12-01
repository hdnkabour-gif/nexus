<?php
// Synthetic seed for the PNEU UI check on the integrated image (NEXUS #25, 2026-12-01).
// Runs INSIDE the release image, against its isolated rehearsal database only (refuses anything else).
// Synthetic data only (example.test, 0600000123). The seller and manager password comes from UI_USER_PASSWORD
// (random per run, never printed). Prints the ids the browser check needs, as JSON.
use App\Enums\{CustomerType, ProductKind, RoleName, Unit};
use App\Models\{Category, Customer, Product, Site, User};
use App\Services\Money\CashRegister;
use App\Services\Stock\StockService;
use App\Enums\StockMovementType;
use Illuminate\Contracts\Console\Kernel;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;
require '/app/vendor/autoload.php';
$app = require '/app/bootstrap/app.php';
$app->make(Kernel::class)->bootstrap();
if (config('database.connections.pgsql.host') !== 'pneu-rc-db' || config('database.connections.pgsql.database') !== 'mouhim_rc') { fwrite(STDERR, "REFUSED\n"); exit(2); }
$pw = (string) getenv('UI_USER_PASSWORD');
if (strlen($pw) < 16) { fwrite(STDERR, "UI_USER_PASSWORD missing\n"); exit(2); }
if (app(\App\Services\InvoiceNumberingApproval::class)->problem() !== null) {
    app(\App\Services\InvoiceNumberingApproval::class)->approve(null);   // the owner step (#20), synthetic
}
$m01 = Site::query()->where('code', 'M01')->firstOrFail();
$owner = User::query()->where('email', 'owner.rc@example.test')->firstOrFail();
$mk = function (string $email, string $name, RoleName $role, string $password) use ($m01) {
    $u = User::query()->create(['name' => $name, 'email' => $email, 'password' => Hash::make($password), 'is_active' => true, 'default_site_id' => $m01->id]);
    $u->assignRole($role->value); $u->sites()->sync([$m01->id]); return $u;
};
$seller = $mk('seller.ui@example.test', 'TEST Vendeur UI', RoleName::Seller, $pw);
$manager = $mk('manager.ui@example.test', 'TEST Gérant UI', RoleName::SiteManager, $pw);
$tech = $mk('technician.ui@example.test', 'TEST Technicien UI', RoleName::Technician, Str::random(32));
$customer = Customer::query()->create(['type' => CustomerType::Individual, 'name' => 'TEST Client UIRC', 'phone' => '0600000123', 'is_active' => true]);
$tyre = Product::query()->create(['kind' => ProductKind::Goods, 'category_id' => Category::query()->where('name', 'Tourisme')->value('id'),
    'name' => 'TEST Pneu UIRC 195/65 R15', 'unit' => Unit::Piece, 'price_retail_cents' => 50000, 'price_pro_cents' => 45000, 'is_active' => true]);
app(StockService::class)->receive($tyre, $m01, 5, 30000, StockMovementType::PurchaseReceipt, $owner, 'TEST réception UI');
$service = Product::query()->create(['kind' => ProductKind::Service, 'category_id' => Category::query()->where('name', 'Pneumatique')->value('id'),
    'name' => 'TEST Montage UIRC', 'unit' => Unit::Piece, 'price_retail_cents' => 5000, 'duration_minutes' => 20, 'is_active' => true]);
app(CashRegister::class)->setFloat($m01, 5000, $owner);
echo json_encode(['site' => $m01->id, 'seller' => $seller->id, 'manager' => $manager->id, 'technician' => $tech->id, 'customer' => $customer->id, 'tyre' => $tyre->id, 'service' => $service->id]), "\n";
