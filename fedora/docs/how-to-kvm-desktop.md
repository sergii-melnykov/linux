<!-- type: how-to -->

# Десктопная виртуалка на KVM вместо VirtualBox

Гость — обычный домен libvirt на `qemu:///system`, рядом с `infra-vm`, `apps-vm` и `ci-vm`. Экран — SPICE на `127.0.0.1`, открывается в GNOME Connections. VirtualBox на хосте не нужен.

Все команды ниже — на `qemu:///system`. Чтобы не писать `-c` каждый раз:

```bash
export LIBVIRT_DEFAULT_URI=qemu:///system
```

## Создать гостя с нуля

Диски `qemu:///system` лежат в `/var/lib/libvirt/images/`. ISO положи туда же: процесс QEMU работает не от твоего пользователя и в `~` без ACL не прочитает.

```bash
sudo cp ~/Downloads/ubuntu-24.04-desktop-amd64.iso /var/lib/libvirt/images/

virt-install \
  --name desk \
  --osinfo ubuntu24.04 \
  --memory 8192 --vcpus 4 --cpu host-passthrough \
  --disk size=40,bus=virtio \
  --cdrom /var/lib/libvirt/images/ubuntu-24.04-desktop-amd64.iso \
  --network network=default,model=virtio \
  --graphics spice,listen=127.0.0.1 --video virtio \
  --noautoconsole
```

Аналог в GUI — `virt-manager` → **New VM**.

## Перенести диск из VirtualBox

1. В VirtualBox выключи гостя полностью (не **Save State**).
2. Если у машины есть снапшоты, диск — цепочка из базового VDI и разностных файлов в `Snapshots/`. Сначала склей их в один VDI, пока VirtualBox ещё установлен:

   ```bash
   VBoxManage clonemedium disk "<последний diff>.vdi" /tmp/flat.vdi --format VDI
   ```

3. Конвертируй в qcow2:

   ```bash
   sudo qemu-img convert -p -f vdi -O qcow2 "<путь>.vdi" /var/lib/libvirt/images/desk.qcow2
   ```

4. Создай домен поверх готового диска. Контроллер и сетевую карту оставь такими, как в VirtualBox (SATA, e1000), чтобы гость загрузился без смены драйверов:

   ```bash
   virt-install \
     --name desk --import \
     --osinfo ubuntu24.04 \
     --memory 8192 --vcpus 4 --cpu host-passthrough \
     --disk path=/var/lib/libvirt/images/desk.qcow2,bus=sata \
     --network network=default,model=e1000,mac=08:00:27:xx:xx:xx \
     --graphics spice,listen=127.0.0.1 --video virtio \
     --noautoconsole
   ```

   - `mac=` — MAC из настроек VirtualBox. Без него гость увидит новую карту, и привязка в netplan/NetworkManager может не сработать.
   - Если в VirtualBox был включён **EFI**, добавь `--boot uefi`. Иначе загрузчик не найдётся.
   - Перейти на `bus=virtio` и `model=virtio` можно позже, через `virsh edit desk`, когда гость уже грузится.

5. Проверь, что гость работает, и только потом удаляй VDI.

## Включить и открыть экран

```bash
virsh start desk
virsh domdisplay desk      # spice://127.0.0.1:<порт>
gnome-connections "$(virsh domdisplay desk)"
```

Порт после каждого старта может быть другим. Вместо Connections подойдут `virt-viewer` или `virt-manager`.

Чтобы окно меняло разрешение гостя и работал буфер обмена, внутри гостя:

```bash
sudo apt install spice-vdagent
```

Потом выйди из сессии и зайди снова.

## VirtualBox → virsh

| VirtualBox | KVM / libvirt |
| --- | --- |
| `VBoxManage list vms` | `virsh list --all` |
| `VBoxManage startvm X` | `virsh start X` |
| `controlvm X acpipowerbutton` | `virsh shutdown X` |
| `controlvm X poweroff` | `virsh destroy X` |
| `controlvm X savestate` | `virsh managedsave X` |
| `snapshot X take S` | `virsh snapshot-create-as X S` |
| `snapshot X restore S` | `virsh snapshot-revert X S` |
| `modifyvm X --memory N` | `virsh setmaxmem X 8G --config` + `virsh setmem X 8G --config` |
| автозапуск | `virsh autostart X` |
| правка любых настроек | `virsh edit X` |
| `.vdi` | `.qcow2` (снапшоты внутри файла) |

## Почему KVM лучше VirtualBox на этом хосте

**Один владелец VT-x.** С ядра 6.12 `kvm_intel` включает VT-x при загрузке (`kvm.enable_virt_at_load=1`). VirtualBox 7.2.2+ на ядре 6.16+ на время работы гостя забирает VT-x у `kvm.ko` вызовами `kvm_disable_virtualization` / `kvm_enable_virtualization` и запускает свой гипервизор. Пока работает гость VirtualBox, гости QEMU падают на входе в VM: `KVM: entry failed, hardware error 0x0`. Разработчик VirtualBox прямо называет такой режим неподдерживаемым. Гость на KVM — обычный процесс QEMU, а `kvm.ko` делит VT-x между всеми такими процессами. Поэтому десктоп и лабораторные ВМ работают одновременно.

**Нет модуля вне дерева ядра.** VirtualBox — это `vboxdrv` через akmod. После каждого обновления ядра модуль пересобирается, а при Secure Boot его нужно подписать ключом MOK. KVM уже входит в ядро Fedora, подписывать нечего.

**Тот же стек, что у лабы.** libvirt, qcow2, `virsh`, автозапуск с хостом. Те же инструменты, снапшоты и бэкапы, что для `infra-vm` и `apps-vm`.

**Быстрее для гостя.** `host-passthrough` отдаёт гостю все флаги CPU хоста. virtio-gpu + SPICE вместо VMSVGA. При желании диск и сеть переводятся на virtio.
