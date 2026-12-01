<?php
// Exactly what the scheduler's onFailure callback does for backup:run (routes/console.php), then the
// number of in-app notifications held by active owners.
require __DIR__.'/_boot.php';
use App\Enums\RoleName;
use App\Models\User;
app(App\Services\Backups\BackupAlerts::class)->taskFailed('backup:run');
echo json_encode(['owner_notifications' => User::role(RoleName::Owner->value)->where('is_active', true)->get()->sum(fn ($u) => $u->notifications()->count())]), "\n";
