import .task.context;
import .task.thread;
import { ThreadState } from .task.thread;

pub const max_run_queue: usize = 32;
pub const invalid_thread: usize = thread.invalid_id;

pub enum SchedulerStatus: i32 {
    ok = 0,
    empty,
    full,
    invalid_thread,
    not_ready,
    duplicate,
    context_save_failed,
}

var run_queue: [32]usize = [0] ** 32;
var queued_count: usize = 0;
var current_thread: usize = thread.invalid_id;
var last_status: SchedulerStatus = SchedulerStatus.ok;

pub fn init(): void {
    var index: usize = 0;
    while index < max_run_queue {
        run_queue[index] = thread.invalid_id;
        index = index + 1;
    }
    queued_count = 0;
    current_thread = thread.invalid_id;
    last_status = SchedulerStatus.ok;
}

fn queue_index(thread_id: usize): usize {
    var index: usize = 0;
    while index < queued_count {
        if run_queue[index] == thread_id {
            return index;
        }
        index = index + 1;
    }
    return max_run_queue;
}

pub fn set_current(thread_id: usize): bool {
    if thread.get(thread_id).id == thread.invalid_id {
        last_status = SchedulerStatus.invalid_thread;
        return false;
    }
    if not thread.mark_running(thread_id) {
        last_status = SchedulerStatus.invalid_thread;
        return false;
    }
    current_thread = thread_id;
    last_status = SchedulerStatus.ok;
    return true;
}

pub fn current(): usize {
    return current_thread;
}

pub fn enqueue(thread_id: usize): bool {
    const entry = thread.get(thread_id);
    if entry.id == thread.invalid_id {
        last_status = SchedulerStatus.invalid_thread;
        return false;
    }
    if entry.state != ThreadState.ready {
        last_status = SchedulerStatus.not_ready;
        return false;
    }
    if queue_index(thread_id) < max_run_queue {
        last_status = SchedulerStatus.duplicate;
        return false;
    }
    if queued_count >= max_run_queue {
        last_status = SchedulerStatus.full;
        return false;
    }
    run_queue[queued_count] = thread_id;
    queued_count = queued_count + 1;
    last_status = SchedulerStatus.ok;
    return true;
}

pub fn enqueue_front(thread_id: usize): bool {
    const entry = thread.get(thread_id);
    if entry.id == thread.invalid_id {
        last_status = SchedulerStatus.invalid_thread;
        return false;
    }
    if entry.state != ThreadState.ready {
        last_status = SchedulerStatus.not_ready;
        return false;
    }
    if queue_index(thread_id) < max_run_queue {
        last_status = SchedulerStatus.duplicate;
        return false;
    }
    if queued_count >= max_run_queue {
        last_status = SchedulerStatus.full;
        return false;
    }
    var index = queued_count;
    while index > 0 {
        run_queue[index] = run_queue[index - 1];
        index = index - 1;
    }
    run_queue[0] = thread_id;
    queued_count = queued_count + 1;
    last_status = SchedulerStatus.ok;
    return true;
}

pub fn peek(): usize {
    if queued_count == 0 {
        last_status = SchedulerStatus.empty;
        return thread.invalid_id;
    }
    last_status = SchedulerStatus.ok;
    return run_queue[0];
}

pub fn dequeue(): usize {
    if queued_count == 0 {
        last_status = SchedulerStatus.empty;
        return thread.invalid_id;
    }
    const thread_id = run_queue[0];
    var index: usize = 1;
    while index < queued_count {
        run_queue[index - 1] = run_queue[index];
        index = index + 1;
    }
    queued_count = queued_count - 1;
    run_queue[queued_count] = thread.invalid_id;
    last_status = SchedulerStatus.ok;
    return thread_id;
}

fn remove_queued(thread_id: usize): bool {
    const found = queue_index(thread_id);
    if found >= max_run_queue {
        return false;
    }
    var index = found + 1;
    while index < queued_count {
        run_queue[index - 1] = run_queue[index];
        index = index + 1;
    }
    queued_count = queued_count - 1;
    run_queue[queued_count] = thread.invalid_id;
    return true;
}

pub fn schedule_next(): usize {
    if queued_count == 0 {
        last_status = SchedulerStatus.empty;
        return current_thread;
    }

    const previous = current_thread;
    const next = dequeue();
    if next == thread.invalid_id {
        return thread.invalid_id;
    }

    const previous_entry = thread.get(previous);
    if previous_entry.id != thread.invalid_id and previous_entry.state == ThreadState.running {
        if not thread.mark_ready(previous) {
            last_status = SchedulerStatus.invalid_thread;
            return thread.invalid_id;
        }
        if not enqueue(previous) {
            return thread.invalid_id;
        }
    }

    if not set_current(next) {
        return thread.invalid_id;
    }
    last_status = SchedulerStatus.ok;
    return next;
}

pub fn schedule_next_saving_current(instruction_pointer: usize, stack_pointer: usize, status_flags: usize): usize {
    const previous = current_thread;
    const previous_entry = thread.get(previous);
    if previous_entry.id == thread.invalid_id {
        last_status = SchedulerStatus.invalid_thread;
        return thread.invalid_id;
    }
    if previous_entry.state == ThreadState.blocked {
        if queued_count == 0 {
            last_status = SchedulerStatus.not_ready;
            return thread.invalid_id;
        }
        return schedule_next();
    }
    if previous_entry.state != ThreadState.running {
        last_status = SchedulerStatus.not_ready;
        return thread.invalid_id;
    }
    if not context.save_resume_state(previous, instruction_pointer, stack_pointer, status_flags) {
        last_status = SchedulerStatus.context_save_failed;
        return thread.invalid_id;
    }
    return schedule_next();
}

pub fn schedule_next_saving_current_to_front(instruction_pointer: usize, stack_pointer: usize, status_flags: usize): usize {
    const previous = current_thread;
    const previous_entry = thread.get(previous);
    if previous_entry.id == thread.invalid_id {
        last_status = SchedulerStatus.invalid_thread;
        return thread.invalid_id;
    }
    if previous_entry.state != ThreadState.running {
        last_status = SchedulerStatus.not_ready;
        return thread.invalid_id;
    }
    if not context.save_resume_state(previous, instruction_pointer, stack_pointer, status_flags) {
        last_status = SchedulerStatus.context_save_failed;
        return thread.invalid_id;
    }
    if queued_count == 0 {
        last_status = SchedulerStatus.empty;
        return thread.invalid_id;
    }
    const next = dequeue();
    if next == thread.invalid_id {
        return thread.invalid_id;
    }
    if not thread.mark_ready(previous) {
        last_status = SchedulerStatus.invalid_thread;
        return thread.invalid_id;
    }
    if not enqueue_front(previous) {
        return thread.invalid_id;
    }
    if not set_current(next) {
        return thread.invalid_id;
    }
    last_status = SchedulerStatus.ok;
    return next;
}

pub fn block_current_saving_context(instruction_pointer: usize, stack_pointer: usize, status_flags: usize): usize {
    const previous = current_thread;
    const previous_entry = thread.get(previous);
    if previous_entry.id == thread.invalid_id {
        last_status = SchedulerStatus.invalid_thread;
        return thread.invalid_id;
    }
    if previous_entry.state != ThreadState.running {
        last_status = SchedulerStatus.not_ready;
        return thread.invalid_id;
    }
    if queued_count == 0 {
        last_status = SchedulerStatus.empty;
        return thread.invalid_id;
    }
    if not context.save_resume_state(previous, instruction_pointer, stack_pointer, status_flags) {
        last_status = SchedulerStatus.context_save_failed;
        return thread.invalid_id;
    }
    if not thread.mark_blocked(previous) {
        last_status = SchedulerStatus.invalid_thread;
        return thread.invalid_id;
    }
    while remove_queued(previous) {
    }
    if queued_count == 0 {
        last_status = SchedulerStatus.empty;
        return thread.invalid_id;
    }

    const next = dequeue();
    if next == thread.invalid_id {
        return thread.invalid_id;
    }
    if not set_current(next) {
        return thread.invalid_id;
    }
    last_status = SchedulerStatus.ok;
    return next;
}

pub fn exit_current(): usize {
    const previous = current_thread;
    const previous_entry = thread.get(previous);
    if previous_entry.id == thread.invalid_id {
        last_status = SchedulerStatus.invalid_thread;
        return thread.invalid_id;
    }
    if previous_entry.state != ThreadState.running {
        last_status = SchedulerStatus.not_ready;
        return thread.invalid_id;
    }
    if not thread.mark_dead(previous) {
        last_status = SchedulerStatus.invalid_thread;
        return thread.invalid_id;
    }
    while remove_queued(previous) {
    }
    if queued_count == 0 {
        last_status = SchedulerStatus.empty;
        return thread.invalid_id;
    }

    const next = dequeue();
    if next == thread.invalid_id {
        return thread.invalid_id;
    }
    if not set_current(next) {
        return thread.invalid_id;
    }
    last_status = SchedulerStatus.ok;
    return next;
}

pub fn count(): usize {
    return queued_count;
}

pub fn status(): SchedulerStatus {
    return last_status;
}
