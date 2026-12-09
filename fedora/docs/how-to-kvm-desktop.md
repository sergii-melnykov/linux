<!-- type: how-to -->

# Рабочий стол melnykov на KVM

Гость `melnykov` — та же Ubuntu, что раньше была в VirtualBox. Диск переведён в qcow2 и запущен как обычный домен libvirt. `infra-vm` и `apps-vm` этим доменом не управляются и лежат в другом каталоге.

GNOME Connections только показывает уже включённый экран. Пункта «включить виртуалку» в его настройках нет. Иконка **melnykov** в меню приложений делает оба шага: включает домен и открывает свежий SPICE-адрес.

## Что где лежит

| | |
| --- | --- |
| Домен | `melnykov`, подключение `qemu:///system` |
| Диск | `/var/lib/libvirt/images/melnykov.qcow2` |
| Исходный VDI | `~/VirtualBox VMs/melnykov/melnykov.vdi` |
| Копия на момент переноса | `~/VirtualBox VMs/backups/melnykov-2026-12-08-saved` |
| Иконка | `~/.local/share/applications/melnykov.desktop` |
| Скрипт иконки | `~/.local/bin/melnykov-open` |

Машина `pc` (i440fx, BIOS). Диск SATA, сеть user NAT (`10.0.2.15/24`), адаптер e1000, MAC `08:00:27:56:6a:b0`. 6 vCPU, режим `host-passthrough`, 18907 МиБ. Видео `virtio`, экран SPICE только на `127.0.0.1`. Корень диска — LUKS. Пользователь внутри гостя — `sergii-melnykov`.

Исходный VDI не удалён. Не запускай эту систему ещё и в VirtualBox. Получатся два разных диска, а на этом ядре гость VirtualBox и гость QEMU вместе не исполняются.

## Включить и открыть экран

Иконка **melnykov** в меню приложений. Если её не видно, закрой обзор приложений и открой снова.

То же самое из терминала сессии. Из скрипта без окна входа `virsh` не пройдёт: нет агента polkit.

```bash
virsh -c qemu:///system start melnykov
virsh -c qemu:///system domdisplay melnykov
```

Вторая команда печатает `spice://127.0.0.1:<порт>`. Порт после каждого старта может быть другим. Этот адрес открывай в GNOME Connections.

Выключить гостя изнутри Ubuntu или так:

```bash
virsh -c qemu:///system shutdown melnykov
```

На загрузке гость спрашивает пароль диска: `Please enter passphrase for disk QEMU_HARDDISK (dm_crypt_0)`. Это тот же пароль, что был в VirtualBox.

## Размер окна и буфер обмена

Пакет в госте ставится после входа, не с хоста: корень зашифрован, и снаружи в него не записать.

```bash
sudo apt install spice-vdagent
```

Выйди из сессии и зайди снова. После этого окно Connections меняет разрешение гостя, буфер обмена работает в обе стороны. Перетаскивание файлов не настроено.

## Иконка

`~/.local/bin/melnykov-open`:

```bash
#!/bin/bash
set -euo pipefail

uri="qemu:///system"
name="melnykov"

state="$(virsh -c "${uri}" domstate "${name}")"
case "${state}" in
  running) ;;
  paused) virsh -c "${uri}" resume "${name}" ;;
  *) virsh -c "${uri}" start "${name}" ;;
esac

display=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  display="$(virsh -c "${uri}" domdisplay "${name}" || true)"
  if [[ "${display}" == spice://* ]]; then
    break
  fi
  sleep 1
done

if [[ "${display}" != spice://* ]]; then
  notify-send "melnykov" "SPICE address did not appear"
  exit 1
fi

exec gnome-connections "${display}"
```

`~/.local/share/applications/melnykov.desktop`:

```ini
[Desktop Entry]
Name=melnykov
Comment=Включить гостя и открыть экран
Exec=/home/sergii/.local/bin/melnykov-open
Icon=org.gnome.Connections
Terminal=false
Type=Application
Categories=Utility;
StartupNotify=true
```

Скрипт должен быть исполняемым (`chmod 0755`). Оба файла лежат в домашнем каталоге, не в git.

## Почему это быстрее VirtualBox

Оба варианта на этом хосте используют VT-x. Разница в том, кто им владеет.

С ядра 6.12 модуль `kvm_intel` включает VT-x при загрузке (`kvm.enable_virt_at_load=1`). VirtualBox 7.2.2 и новее на ядре 6.16+ не ведёт гостя как клиента `kvm.ko`. Он берёт и отдаёт VT-x вызовами `kvm_enable_virtualization` / `kvm_disable_virtualization` и на это время запускает свой гипервизор. Пока гость VirtualBox исполняется, гость QEMU падает на входе в VM: `KVM: entry failed, hardware error 0x0`. Одновременная работа двух гипервизоров на этом ядре — отказ, это прямо сказано разработчиком VirtualBox.

`melnykov` — обычный процесс QEMU/KVM, как `infra-vm` и `apps-vm`. `kvm.ko` делит VT-x между такими процессами, поэтому все три гостя работают сразу. Отдельного модуля `vboxdrv` на пути этого гостя нет.

Процессор отдан как `host-passthrough`: гость видит флаги CPU хоста. Экран идёт через virtio-gpu и SPICE на `127.0.0.1`, а не через VMSVGA VirtualBox. Диск оставлен SATA, как в исходной машине, чтобы Ubuntu загрузилась без смены контроллера. Ускорение диска через virtio сюда не входит.
