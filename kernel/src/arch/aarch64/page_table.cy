import { LeafEntry, Spec, TableEntry } from .memory.page_table;
import .memory.identity_map;
import .memory.page_table as common_page_table;
import .memory.map as memory_map;
import .memory.page_table_pages;
import .memory.phys;
import .memory.vm;

// AArch64 uses the EL1 4 KiB translation-granule shape for the initial kernel
// plan. Descriptor bits and MAIR/TCR programming stay arch-local; this module
// only publishes the format facts common VM planning can depend on.
pub const arch_id: i32 = common_page_table.arch_aarch64;

pub fn spec(): Spec {
    return Spec {
        page_size: 4096,
        page_offset_bits: 12,
        level_count: 4,
        level_index_bits: 9,
        entries_per_table: 512,
        entry_size: 8,
        virtual_address_bits: 48,
        physical_address_bits: 40,
    };
}

pub const descriptor_valid: usize = 1;
pub const descriptor_table_or_page: usize = 2;
pub const attr_index_normal: usize = 0 << 2;
pub const attr_index_device: usize = 1 << 2;
pub const access_flag: usize = 1 << 10;
pub const user_accessible: usize = 1 << 6;
pub const read_only: usize = 1 << 7;
pub const privileged_execute_never: usize = 1 << 53;
pub const unprivileged_execute_never: usize = 1 << 54;
pub const output_address_mask: usize = 0x0000fffffffff000;
pub const mair_attr_normal_wbwa: usize = 0xff;
pub const mair_attr_device_ngnre: usize = 0x04 << 8;
pub const tcr_t0sz_48_bit: usize = 16;
pub const tcr_t1sz_48_bit: usize = 16 << 16;
pub const tcr_irgn0_write_back: usize = 1 << 8;
pub const tcr_orgn0_write_back: usize = 1 << 10;
pub const tcr_sh0_inner: usize = 3 << 12;
pub const tcr_irgn1_write_back: usize = 1 << 24;
pub const tcr_orgn1_write_back: usize = 1 << 26;
pub const tcr_sh1_inner: usize = 3 << 28;
pub const tcr_tg1_4k: usize = 2 << 30;
pub const tcr_ips_40_bit: usize = 2 << 32;
pub const sctlr_mmu_enable: usize = 1;
pub const sctlr_alignment_check: usize = 1 << 1;
pub const sctlr_data_cache_enable: usize = 1 << 2;
pub const sctlr_stack_alignment_check: usize = 1 << 3;
pub const sctlr_instruction_cache_enable: usize = 1 << 12;

fn attr_for_rights(kind: i32, rights: u8): usize {
    const no_write = (rights & vm.rights_write) == 0;
    const no_exec = (rights & vm.rights_execute) == 0;
    const user_page = (rights & vm.rights_user) != 0;
    var attr = descriptor_valid | descriptor_table_or_page | access_flag;
    if kind == memory_map.kind_device_mmio {
        attr = attr | attr_index_device;
    } else {
        attr = attr | attr_index_normal;
    }
    if no_write {
        attr = attr | read_only;
    }
    if no_exec {
        attr = attr | privileged_execute_never;
    }
    if user_page {
        attr = attr | user_accessible;
        if no_exec {
            attr = attr | unprivileged_execute_never;
        } else {
            attr = attr | privileged_execute_never;
        }
    } else {
        attr = attr | unprivileged_execute_never;
    }
    return attr;
}

// Encodes a 4 KiB level-3 page descriptor for the bootstrap mapping plan. Block
// descriptors are intentionally separate future work.
pub fn encode_leaf(phys: usize, rights: u8): LeafEntry {
    return encode_leaf_for_kind(memory_map.kind_free_ram, phys, rights);
}

pub fn encode_leaf_for_kind(kind: i32, phys: usize, rights: u8): LeafEntry {
    return LeafEntry {
        raw: (phys & output_address_mask) | attr_for_rights(kind, rights),
    };
}

// Encodes a non-leaf table descriptor that points at the next translation
// table. VM owns table allocation; AArch64 owns the descriptor bit layout.
pub fn encode_table(phys: usize): TableEntry {
    return TableEntry {
        raw: (phys & output_address_mask) | descriptor_valid | descriptor_table_or_page,
    };
}

pub fn leaf_phys(entry: LeafEntry): usize {
    return entry.raw & output_address_mask;
}

pub fn leaf_is_writable(entry: LeafEntry): bool {
    return (entry.raw & read_only) == 0;
}

pub fn leaf_is_executable(entry: LeafEntry): bool {
    return (entry.raw & privileged_execute_never) == 0;
}

pub fn leaf_is_user_accessible(entry: LeafEntry): bool {
    return (entry.raw & user_accessible) != 0;
}

pub fn table_phys(entry: TableEntry): usize {
    return entry.raw & output_address_mask;
}

pub fn activation_ttbr0(root_table_phys: usize): usize {
    return root_table_phys & output_address_mask;
}

// MAIR index 0 is normal cached RAM; index 1 is device memory for MMIO leaves.
pub fn activation_mair(): usize {
    return mair_attr_normal_wbwa | mair_attr_device_ngnre;
}

// Initial EL1 translation regime: the same bootstrap root is installed for
// TTBR0 and TTBR1 so both identity mappings and the high-half heap alias work.
// QEMU's cortex-a53 model exposes a 40-bit physical-address range, so the
// bootstrap TCR must not request a wider IPS value.
pub fn activation_tcr(): usize {
    return tcr_t0sz_48_bit | tcr_irgn0_write_back | tcr_orgn0_write_back | tcr_sh0_inner | tcr_t1sz_48_bit | tcr_irgn1_write_back | tcr_orgn1_write_back | tcr_sh1_inner | tcr_tg1_4k | tcr_ips_40_bit;
}

// First activation only turns on translation. Cache and alignment policy should
// be enabled as a separate step once the early identity map is proven stable.
pub fn activation_sctlr_set_bits(): usize {
    return sctlr_mmu_enable;
}

fn ensure_child_table(parent_page: usize, entry_index: usize, tables: Spec): usize {
    const existing = vm.read_bootstrap_table_entry(parent_page, entry_index, tables);
    if existing != 0 {
        return vm.bootstrap_table_page_index(table_phys(TableEntry {
            raw: existing
        }));
    }

    const child = vm.allocate_bootstrap_table_page();
    if child == 0 {
        return tables.entries_per_table;
    }
    const entry = encode_table(child);
    if not vm.write_bootstrap_table_entry(parent_page, entry_index, tables, entry.raw) {
        return tables.entries_per_table;
    }
    return vm.bootstrap_table_page_index(child);
}

fn leaf_table_page_for_virt(tables: Spec, virt: usize, create: bool): usize {
    var table_page: usize = 0;
    var level: usize = 0;
    while level < tables.level_count - 1 {
        const entry_index = vm.page_table_level_index(virt, tables, level);
        if create {
            table_page = ensure_child_table(table_page, entry_index, tables);
        } else {
            const raw = vm.read_bootstrap_table_entry(table_page, entry_index, tables);
            if raw == 0 {
                return tables.entries_per_table;
            }
            table_page = vm.bootstrap_table_page_index(table_phys(TableEntry {
                raw: raw
            }));
        }
        if table_page >= vm.bootstrap_table_page_count() {
            return tables.entries_per_table;
        }
        level = level + 1;
    }
    return table_page;
}

fn ensure_child_table_phys(root_table: usize, parent_table: usize, entry_index: usize, tables: Spec): usize {
    const existing = vm.read_table_entry(parent_table, entry_index, tables);
    if existing != 0 {
        return table_phys(TableEntry {
            raw: existing
        });
    }

    const child = phys.alloc_page();
    if child == 0 {
        return 0;
    }
    if not identity_map.map_page(child) {
        return 0;
    }
    if not vm.zero_table_page(child, tables) {
        return 0;
    }
    const entry = encode_table(child);
    if not vm.write_table_entry(parent_table, entry_index, tables, entry.raw) {
        return 0;
    }
    if not page_table_pages.record_for_root(root_table, child) {
        return 0;
    }
    return child;
}

fn leaf_table_phys_for_virt(root_table: usize, tables: Spec, virt: usize, create: bool): usize {
    var table_phys_addr: usize = root_table;
    var level: usize = 0;
    while level < tables.level_count - 1 {
        const entry_index = vm.page_table_level_index(virt, tables, level);
        if create {
            table_phys_addr = ensure_child_table_phys(root_table, table_phys_addr, entry_index, tables);
        } else {
            const raw = vm.read_table_entry(table_phys_addr, entry_index, tables);
            if raw == 0 {
                return 0;
            }
            table_phys_addr = table_phys(TableEntry {
                raw: raw
            });
        }
        if table_phys_addr == 0 {
            return 0;
        }
        level = level + 1;
    }
    return table_phys_addr;
}

pub fn map_bootstrap_page_for_kind(tables: Spec, kind: i32, virt: usize, phys: usize, rights: u8): bool {
    if not vm.validate_page_mapping(virt, phys, rights, tables) {
        return false;
    }

    const table_page = leaf_table_page_for_virt(tables, virt, true);
    if table_page >= vm.bootstrap_table_page_count() {
        return false;
    }

    const leaf_index = vm.page_table_level_index(virt, tables, tables.level_count - 1);
    if vm.read_bootstrap_table_entry(table_page, leaf_index, tables) != 0 {
        return false;
    }
    const leaf = encode_leaf_for_kind(kind, phys, rights);
    return vm.write_bootstrap_table_entry(table_page, leaf_index, tables, leaf.raw);
}

pub fn map_bootstrap_page(tables: Spec, virt: usize, phys: usize, rights: u8): bool {
    return map_bootstrap_page_for_kind(tables, memory_map.kind_free_ram, virt, phys, rights);
}

pub fn map_user_page(root_table: usize, tables: Spec, virt: usize, phys_addr: usize, rights: u8): bool {
    if not vm.validate_user_page_mapping(virt, phys_addr, rights, tables) {
        return false;
    }
    if root_table == 0 {
        return false;
    }
    if not vm.is_page_aligned(root_table, tables.page_size) {
        return false;
    }

    const table_phys_addr = leaf_table_phys_for_virt(root_table, tables, virt, true);
    if table_phys_addr == 0 {
        return false;
    }
    const leaf_index = vm.page_table_level_index(virt, tables, tables.level_count - 1);
    if vm.read_table_entry(table_phys_addr, leaf_index, tables) != 0 {
        return false;
    }
    const leaf = encode_leaf(phys_addr, rights);
    return vm.write_table_entry(table_phys_addr, leaf_index, tables, leaf.raw);
}

pub fn map_kernel_page(root_table: usize, tables: Spec, kind: i32, virt: usize, phys_addr: usize, rights: u8): bool {
    if not vm.validate_page_mapping(virt, phys_addr, rights, tables) {
        return false;
    }
    if not vm.rights_are_kernel(rights) {
        return false;
    }
    if root_table == 0 {
        return false;
    }
    if not vm.is_page_aligned(root_table, tables.page_size) {
        return false;
    }

    const table_phys_addr = leaf_table_phys_for_virt(root_table, tables, virt, true);
    if table_phys_addr == 0 {
        return false;
    }
    const leaf_index = vm.page_table_level_index(virt, tables, tables.level_count - 1);
    if vm.read_table_entry(table_phys_addr, leaf_index, tables) != 0 {
        return false;
    }
    const leaf = encode_leaf_for_kind(kind, phys_addr, rights);
    return vm.write_table_entry(table_phys_addr, leaf_index, tables, leaf.raw);
}

pub fn unmap_bootstrap_page(tables: Spec, virt: usize): bool {
    if not vm.is_page_aligned(virt, tables.page_size) {
        return false;
    }
    const table_page = leaf_table_page_for_virt(tables, virt, false);
    if table_page >= vm.bootstrap_table_page_count() {
        return false;
    }
    const leaf_index = vm.page_table_level_index(virt, tables, tables.level_count - 1);
    if vm.read_bootstrap_table_entry(table_page, leaf_index, tables) == 0 {
        return false;
    }
    return vm.write_bootstrap_table_entry(table_page, leaf_index, tables, 0);
}

pub fn lookup_user_phys(root_table: usize, tables: Spec, virt: usize): usize {
    if not vm.is_page_aligned(virt, tables.page_size) {
        return 0;
    }
    if root_table == 0 {
        return 0;
    }
    if not vm.is_page_aligned(root_table, tables.page_size) {
        return 0;
    }

    const table_phys_addr = leaf_table_phys_for_virt(root_table, tables, virt, false);
    if table_phys_addr == 0 {
        return 0;
    }
    const leaf_index = vm.page_table_level_index(virt, tables, tables.level_count - 1);
    const raw = vm.read_table_entry(table_phys_addr, leaf_index, tables);
    if raw == 0 {
        return 0;
    }
    return leaf_phys(LeafEntry {
        raw: raw
    });
}

pub fn populate_bootstrap_tables(tables: Spec): bool {
    var request_index: usize = 0;
    while request_index < vm.mapping_request_count() {
        const virt_start = vm.mapping_request_virt_start(request_index);
        const phys_start = vm.mapping_request_phys_start(request_index);
        const size = vm.mapping_request_size(request_index);
        const rights = vm.mapping_request_rights(request_index);
        const kind = vm.mapping_request_kind(request_index);
        var offset: usize = 0;
        while offset < size {
            if not map_bootstrap_page_for_kind(tables, kind, virt_start + offset, phys_start + offset, rights) {
                return false;
            }
            offset = offset + tables.page_size;
        }
        request_index = request_index + 1;
    }
    return true;
}

pub fn lookup_bootstrap_phys(tables: Spec, virt: usize): usize {
    const table_page = leaf_table_page_for_virt(tables, virt, false);
    if table_page >= vm.bootstrap_table_page_count() {
        return 0;
    }

    const leaf_index = vm.page_table_level_index(virt, tables, tables.level_count - 1);
    const raw = vm.read_bootstrap_table_entry(table_page, leaf_index, tables);
    if raw == 0 {
        return 0;
    }
    return leaf_phys(LeafEntry {
        raw: raw
    });
}
