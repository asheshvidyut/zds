//! B-Tree implementation in Zig.
//!
//! A B-Tree is a self-balancing tree data structure that maintains sorted data and allows searches,
//! sequential access, insertions, and deletions in logarithmic time. The B-Tree is a generalization
//! of a binary search tree in that a node can have more than two children.
//!
//! Properties:
//! 1. All leaves are at the same level.
//! 2. A B-Tree is defined by the term minimum degree 't'. The value of t depends upon disk block size.
//! 3. Every node except root must contain at least t-1 keys. The root may contain minimum 1 key.
//! 4. All nodes (including root) may contain at most 2t - 1 keys.
//! 5. Number of children of a node is equal to the number of keys in it plus 1.
//! 6. All keys of a node are sorted in increasing order. The child between two keys k1 and k2 contains all keys in the range from k1 and k2.
//! 7. B-Tree grows and shrinks from the root which is unlike Binary Search Tree. Binary Search Trees grow downward and also shrink from downward.
//! 8. Like other balanced Binary Search Trees, time complexity to search, insert and delete is O(log n).

const std = @import("std");
const Allocator = std.mem.Allocator;
const Order = std.math.Order;
const assert = std.debug.assert;

pub fn BTree(comptime Key: type, comptime Value: type) type {
    const Context = struct {
        pub fn cmp(self: @This(), a: Key, b: Key) Order {
            _ = self;
            if (Key == []const u8) {
                return std.mem.order(u8, a, b);
            }
            return std.math.order(a, b);
        }
    };
    return BTreeWithOptions(Key, Value, Context);
}

pub fn BTreeWithOptions(comptime Key: type, comptime Value: type, comptime Context: type) type {
    return struct {
        const Self = @This();

        pub const Node = struct {
            keys: std.ArrayListUnmanaged(Key),
            values: std.ArrayListUnmanaged(Value),
            children: std.ArrayListUnmanaged(*Node), // Child pointers
            is_leaf: bool,

            pub fn init(allocator: Allocator, is_leaf: bool, capacity: usize) !*Node {
                const node = try allocator.create(Node);
                node.* = Node{
                    .keys = try std.ArrayListUnmanaged(Key).initCapacity(allocator, capacity),
                    .values = try std.ArrayListUnmanaged(Value).initCapacity(allocator, capacity),
                    .children = if (is_leaf)
                        std.ArrayListUnmanaged(*Node){}
                    else
                        try std.ArrayListUnmanaged(*Node).initCapacity(allocator, capacity + 1),
                    .is_leaf = is_leaf,
                };
                return node;
            }

            pub fn deinit(self: *Node, allocator: Allocator) void {
                self.keys.deinit(allocator);
                self.values.deinit(allocator);
                self.children.deinit(allocator);
                allocator.destroy(self);
            }
        };

        root: ?*Node,
        allocator: Allocator,
        ctx: Context,
        t: usize, // Minimum degree

        pub fn init(allocator: Allocator, ctx: Context, t: usize) Self {
            assert(t >= 2);
            return Self{
                .root = null,
                .allocator = allocator,
                .ctx = ctx,
                .t = t,
            };
        }

        pub fn deinit(self: *Self) void {
            if (self.root) |r| {
                self.freeNode(r);
            }
            self.root = null;
        }

        fn freeNode(self: *Self, node: *Node) void {
            if (!node.is_leaf) {
                for (node.children.items) |child| {
                    self.freeNode(child);
                }
            }
            node.deinit(self.allocator);
        }

        pub fn search(self: Self, key: Key) ?Value {
            return self.searchNode(self.root, key);
        }

        fn searchNode(self: Self, node_opt: ?*Node, key: Key) ?Value {
            const node = node_opt orelse return null;

            // Find the first key greater than or equal to k
            var i: usize = 0;
            while (i < node.keys.items.len) : (i += 1) {
                const order = self.ctx.cmp(key, node.keys.items[i]);
                if (order == .eq) {
                    return node.values.items[i];
                }
                if (order == .lt) {
                    break;
                }
            }

            if (node.is_leaf) {
                return null;
            }

            return self.searchNode(node.children.items[i], key);
        }

        pub fn insert(self: *Self, key: Key, value: Value) !void {
            if (self.root == null) {
                const node = try Node.init(self.allocator, true, 2 * self.t - 1);
                try node.keys.append(self.allocator, key);
                try node.values.append(self.allocator, value);
                self.root = node;
            } else {
                const root = self.root.?;
                if (root.keys.items.len == 2 * self.t - 1) {
                    const s = try Node.init(self.allocator, false, 2 * self.t);
                    self.root = s;
                    try s.children.append(self.allocator, root);
                    try self.splitChild(s, 0);
                    try self.insertNonFull(s, key, value);
                } else {
                    try self.insertNonFull(root, key, value);
                }
            }
        }

        // Correct implementation of splitChild
        fn splitChildFixed(self: *Self, x: *Node, i: usize) !void {
            const t = self.t;
            const y = x.children.items[i];
            const z = try Node.init(self.allocator, y.is_leaf, 2 * t - 1);

            // z stores t-1 keys
            try z.keys.appendSlice(self.allocator, y.keys.items[t..]);
            try z.values.appendSlice(self.allocator, y.values.items[t..]);

            if (!y.is_leaf) {
                try z.children.appendSlice(self.allocator, y.children.items[t..]);
            }

            // Median key/value to move up
            const median_key = y.keys.items[t - 1];
            const median_val = y.values.items[t - 1];

            // Adjust y count to t-1
            y.keys.shrinkRetainingCapacity(t - 1);
            y.values.shrinkRetainingCapacity(t - 1);
            if (!y.is_leaf) {
                y.children.shrinkRetainingCapacity(t);
            }

            try x.children.insert(self.allocator, i + 1, z);
            try x.keys.insert(self.allocator, i, median_key);
            try x.values.insert(self.allocator, i, median_val);
        }

        fn insertNonFull(self: *Self, x: *Node, key: Key, value: Value) !void {
            // var i: usize = x.keys.items.len; // Index of last key (Unused)

            if (x.is_leaf) {
                // Find location to insert
                // Insert key such that it remains sorted
                // We'll traverse backwards
                // Or since we use ArrayList, we can find index and insert.
                // Standard B-Tree algorithms usually move elements.

                // Optimization: Binary search for position?
                // For now, linear scan backwards is fine for small t.

                // Zig array list insert is O(N).
                // Let's find index.
                var insert_idx: usize = 0;
                while (insert_idx < x.keys.items.len) : (insert_idx += 1) {
                    const order = self.ctx.cmp(key, x.keys.items[insert_idx]);
                    if (order == .lt) break;
                    if (order == .eq) {
                        // Key exists, update value?
                        x.values.items[insert_idx] = value;
                        return;
                    }
                }

                try x.keys.insert(self.allocator, insert_idx, key);
                try x.values.insert(self.allocator, insert_idx, value);
            } else {
                // Find child
                // Loop backwards or forwards?
                // Standard is backwards or appropriate child.
                // keys: k0, k1, k2
                // children: c0, c1, c2, c3
                // if key < k0, c0
                // if k0 < key < k1, c1
                // ...

                var child_idx: usize = 0;
                while (child_idx < x.keys.items.len) : (child_idx += 1) {
                    const order = self.ctx.cmp(key, x.keys.items[child_idx]);
                    if (order == .lt) break;
                    if (order == .eq) {
                        x.values.items[child_idx] = value;
                        return;
                    }
                }

                // child_idx is now the index of child to descend to
                // Check if that child is full
                if (x.children.items[child_idx].keys.items.len == 2 * self.t - 1) {
                    try self.splitChildFixed(x, child_idx);
                    // After split, x has a new key at child_idx.
                    // We need to decide whether to go to the left child (child_idx) or new right child (child_idx+1)
                    // Compare key with the new key at x.keys[child_idx]
                    const order = self.ctx.cmp(key, x.keys.items[child_idx]);
                    if (order == .gt) {
                        child_idx += 1;
                    } else if (order == .eq) {
                        x.values.items[child_idx] = value;
                        return;
                    }
                }

                try self.insertNonFull(x.children.items[child_idx], key, value);
            }
        }

        // Redefine splitChild to use the fixed version
        fn splitChild(self: *Self, x: *Node, i: usize) !void {
            return self.splitChildFixed(x, i);
        }

        pub fn delete(self: *Self, key: Key) bool {
            const root = self.root orelse return false;
            const deleted = self.deleteFromNode(root, key);

            if (root.keys.items.len == 0) {
                if (root.is_leaf) {
                    root.deinit(self.allocator);
                    self.root = null;
                } else {
                    const new_root = root.children.items[0];
                    root.children.shrinkRetainingCapacity(0);
                    root.deinit(self.allocator);
                    self.root = new_root;
                }
            }

            return deleted;
        }

        fn deleteFromNode(self: *Self, node: *Node, key: Key) bool {
            const t = self.t;

            var idx: usize = 0;
            while (idx < node.keys.items.len) : (idx += 1) {
                const order = self.ctx.cmp(key, node.keys.items[idx]);
                if (order != .gt) break;
            }

            const key_in_node = idx < node.keys.items.len and
                self.ctx.cmp(key, node.keys.items[idx]) == .eq;

            if (node.is_leaf) {
                if (key_in_node) {
                    _ = node.keys.orderedRemove(idx);
                    _ = node.values.orderedRemove(idx);
                    return true;
                }
                return false;
            }

            if (key_in_node) {
                return self.deleteFromInternal(node, idx);
            } else {
                return self.deleteFromChild(node, idx, key, t);
            }
        }

        fn deleteFromInternal(self: *Self, node: *Node, idx: usize) bool {
            const t = self.t;
            const left_child = node.children.items[idx];
            const right_child = node.children.items[idx + 1];

            if (left_child.keys.items.len >= t) {
                const pred = getPredecessor(left_child);
                node.keys.items[idx] = pred.key;
                node.values.items[idx] = pred.value;
                return self.deleteFromNode(left_child, pred.key);
            } else if (right_child.keys.items.len >= t) {
                const succ = getSuccessor(right_child);
                node.keys.items[idx] = succ.key;
                node.values.items[idx] = succ.value;
                return self.deleteFromNode(right_child, succ.key);
            } else {
                const key_to_delete = node.keys.items[idx];
                self.merge(node, idx);
                return self.deleteFromNode(left_child, key_to_delete);
            }
        }

        fn deleteFromChild(self: *Self, node: *Node, idx: usize, key: Key, t: usize) bool {
            const child = node.children.items[idx];

            if (child.keys.items.len < t) {
                self.fill(node, idx, t);
            }

            const actual_idx = if (idx >= node.children.items.len) idx - 1 else idx;
            return self.deleteFromNode(node.children.items[actual_idx], key);
        }

        fn getPredecessor(node: *Node) struct { key: Key, value: Value } {
            var curr = node;
            while (!curr.is_leaf) {
                curr = curr.children.items[curr.children.items.len - 1];
            }
            const last_idx = curr.keys.items.len - 1;
            return .{ .key = curr.keys.items[last_idx], .value = curr.values.items[last_idx] };
        }

        fn getSuccessor(node: *Node) struct { key: Key, value: Value } {
            var curr = node;
            while (!curr.is_leaf) {
                curr = curr.children.items[0];
            }
            return .{ .key = curr.keys.items[0], .value = curr.values.items[0] };
        }

        fn fill(self: *Self, node: *Node, idx: usize, t: usize) void {
            if (idx > 0 and node.children.items[idx - 1].keys.items.len >= t) {
                self.borrowFromPrev(node, idx);
            } else if (idx < node.children.items.len - 1 and
                node.children.items[idx + 1].keys.items.len >= t)
            {
                self.borrowFromNext(node, idx);
            } else {
                if (idx < node.children.items.len - 1) {
                    self.merge(node, idx);
                } else {
                    self.merge(node, idx - 1);
                }
            }
        }

        fn borrowFromPrev(self: *Self, node: *Node, idx: usize) void {
            const child = node.children.items[idx];
            const sibling = node.children.items[idx - 1];

            child.keys.insert(self.allocator, 0, node.keys.items[idx - 1]) catch return;
            child.values.insert(self.allocator, 0, node.values.items[idx - 1]) catch return;

            const sib_last = sibling.keys.items.len - 1;
            node.keys.items[idx - 1] = sibling.keys.items[sib_last];
            node.values.items[idx - 1] = sibling.values.items[sib_last];

            if (!child.is_leaf) {
                const last_child = sibling.children.items[sibling.children.items.len - 1];
                child.children.insert(self.allocator, 0, last_child) catch return;
                sibling.children.shrinkRetainingCapacity(sibling.children.items.len - 1);
            }

            sibling.keys.shrinkRetainingCapacity(sib_last);
            sibling.values.shrinkRetainingCapacity(sib_last);
        }

        fn borrowFromNext(self: *Self, node: *Node, idx: usize) void {
            const child = node.children.items[idx];
            const sibling = node.children.items[idx + 1];

            child.keys.append(self.allocator, node.keys.items[idx]) catch return;
            child.values.append(self.allocator, node.values.items[idx]) catch return;

            node.keys.items[idx] = sibling.keys.items[0];
            node.values.items[idx] = sibling.values.items[0];
            _ = sibling.keys.orderedRemove(0);
            _ = sibling.values.orderedRemove(0);

            if (!child.is_leaf) {
                child.children.append(self.allocator, sibling.children.items[0]) catch return;
                _ = sibling.children.orderedRemove(0);
            }
        }

        fn merge(self: *Self, node: *Node, idx: usize) void {
            const left = node.children.items[idx];
            const right = node.children.items[idx + 1];

            left.keys.append(self.allocator, node.keys.items[idx]) catch return;
            left.values.append(self.allocator, node.values.items[idx]) catch return;

            left.keys.appendSlice(self.allocator, right.keys.items) catch return;
            left.values.appendSlice(self.allocator, right.values.items) catch return;

            if (!left.is_leaf) {
                left.children.appendSlice(self.allocator, right.children.items) catch return;
            }

            _ = node.keys.orderedRemove(idx);
            _ = node.values.orderedRemove(idx);
            _ = node.children.orderedRemove(idx + 1);

            right.keys.deinit(self.allocator);
            right.values.deinit(self.allocator);
            right.children.deinit(self.allocator);
            self.allocator.destroy(right);
        }

        pub const Iterator = struct {
            // Simplified iterator: perform in-order traversal and yield values.

            const StackItem = struct {
                node: *Node,
                index: usize,
            };

            stack: std.ArrayListUnmanaged(StackItem),
            allocator: Allocator,

            pub fn init(allocator: Allocator, root: ?*Node) Iterator {
                var list = std.ArrayListUnmanaged(StackItem){};
                if (root) |r| {
                    pushLeft(r, &list, allocator);
                }
                return Iterator{
                    .stack = list,
                    .allocator = allocator,
                };
            }

            pub fn deinit(self: *Iterator) void {
                self.stack.deinit(self.allocator);
            }

            fn pushLeft(node: *Node, stack: *std.ArrayListUnmanaged(StackItem), allocator: Allocator) void {
                var curr = node;
                while (true) {
                    stack.append(allocator, .{ .node = curr, .index = 0 }) catch return;
                    if (curr.is_leaf) break;
                    curr = curr.children.items[0];
                }
            }

            pub fn next(self: *Iterator) ?struct { key: Key, value: Value } {
                if (self.stack.items.len == 0) return null;

                // Peek at top
                var top = &self.stack.items[self.stack.items.len - 1];

                if (top.index < top.node.keys.items.len) {
                    const k = top.node.keys.items[top.index];
                    const v = top.node.values.items[top.index];

                    top.index += 1;

                    if (!top.node.is_leaf) {
                        pushLeft(top.node.children.items[top.index], &self.stack, self.allocator);
                    }

                    return .{ .key = k, .value = v };
                } else {
                    _ = self.stack.pop();
                    return self.next();
                }
            }
        };

        pub fn iterator(self: *Self) Iterator {
            return Iterator.init(self.allocator, self.root);
        }
    };
}

test "BTree basic operations" {
    const testing = std.testing;
    const allocator = testing.allocator;

    // t=2 (2-3-4 tree)
    var tree = BTree(u32, u32).init(allocator, .{}, 2);
    defer tree.deinit();

    try tree.insert(10, 100);
    try tree.insert(20, 200);
    try tree.insert(5, 50);
    try tree.insert(6, 60);
    try tree.insert(12, 120);
    try tree.insert(30, 300);
    try tree.insert(7, 70); // Should cause split if t=2 (max 3 keys)
    try tree.insert(17, 170);

    // Search
    try testing.expectEqual(@as(?u32, 100), tree.search(10));
    try testing.expectEqual(@as(?u32, 200), tree.search(20));
    try testing.expectEqual(@as(?u32, 50), tree.search(5));
    try testing.expectEqual(@as(?u32, 170), tree.search(17));
    try testing.expect(tree.search(999) == null);

    // Iterator
    var it = tree.iterator();
    defer it.deinit();

    var count: usize = 0;
    var last_key: u32 = 0;
    while (it.next()) |entry| {
        if (count > 0) {
            try testing.expect(entry.key > last_key);
        }
        last_key = entry.key;
        count += 1;
    }
    try testing.expectEqual(@as(usize, 8), count);
}

test "BTree delete operations" {
    const testing = std.testing;
    const allocator = testing.allocator;

    // t=2 (2-3-4 tree)
    var tree = BTree(u32, u32).init(allocator, .{}, 2);
    defer tree.deinit();

    // Insert keys
    try tree.insert(10, 100);
    try tree.insert(20, 200);
    try tree.insert(5, 50);
    try tree.insert(6, 60);
    try tree.insert(12, 120);
    try tree.insert(30, 300);
    try tree.insert(7, 70);
    try tree.insert(17, 170);

    // Delete a leaf key
    try testing.expect(tree.delete(7));
    try testing.expect(tree.search(7) == null);
    try testing.expectEqual(@as(?u32, 60), tree.search(6));

    // Delete non-existent key
    try testing.expect(!tree.delete(999));

    // Delete more keys
    try testing.expect(tree.delete(20));
    try testing.expect(tree.search(20) == null);

    try testing.expect(tree.delete(10));
    try testing.expect(tree.search(10) == null);

    // Verify remaining keys
    try testing.expectEqual(@as(?u32, 50), tree.search(5));
    try testing.expectEqual(@as(?u32, 60), tree.search(6));
    try testing.expectEqual(@as(?u32, 120), tree.search(12));
    try testing.expectEqual(@as(?u32, 170), tree.search(17));
    try testing.expectEqual(@as(?u32, 300), tree.search(30));

    // Count remaining via iterator
    var it = tree.iterator();
    defer it.deinit();
    var count: usize = 0;
    while (it.next()) |_| {
        count += 1;
    }
    try testing.expectEqual(@as(usize, 5), count);
}

test "BTree delete all keys" {
    const testing = std.testing;
    const allocator = testing.allocator;

    var tree = BTree(u32, u32).init(allocator, .{}, 2);
    defer tree.deinit();

    // Insert and delete all
    try tree.insert(1, 10);
    try tree.insert(2, 20);
    try tree.insert(3, 30);

    try testing.expect(tree.delete(1));
    try testing.expect(tree.delete(2));
    try testing.expect(tree.delete(3));

    // Tree should be empty
    try testing.expect(tree.search(1) == null);
    try testing.expect(tree.search(2) == null);
    try testing.expect(tree.search(3) == null);
    try testing.expect(tree.root == null);
}

test "BTree delete causes merge and borrow" {
    const testing = std.testing;
    const allocator = testing.allocator;

    // t=3 for more interesting structure
    var tree = BTree(u32, u32).init(allocator, .{}, 3);
    defer tree.deinit();

    // Insert enough keys to create a multi-level tree
    var i: u32 = 1;
    while (i <= 20) : (i += 1) {
        try tree.insert(i, i * 10);
    }

    // Delete keys in various orders to trigger merges and borrows
    try testing.expect(tree.delete(1));
    try testing.expect(tree.delete(5));
    try testing.expect(tree.delete(10));
    try testing.expect(tree.delete(15));
    try testing.expect(tree.delete(20));

    // Verify remaining keys
    try testing.expectEqual(@as(?u32, 20), tree.search(2));
    try testing.expectEqual(@as(?u32, 30), tree.search(3));
    try testing.expectEqual(@as(?u32, 190), tree.search(19));

    // Verify deleted keys are gone
    try testing.expect(tree.search(1) == null);
    try testing.expect(tree.search(5) == null);
    try testing.expect(tree.search(10) == null);
    try testing.expect(tree.search(15) == null);
    try testing.expect(tree.search(20) == null);

    // Count remaining
    var it = tree.iterator();
    defer it.deinit();
    var count: usize = 0;
    while (it.next()) |_| {
        count += 1;
    }
    try testing.expectEqual(@as(usize, 15), count);
}
