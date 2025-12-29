source: [:0]const u8,
offset: u32,
kind: Token_Kind,
len: u32,
error_reported: bool,

pub const Token_Kind = enum {
    eof,
    unrecognized_character,
    linespace,
    newline,
    number,
    identifier,
    comment,
    @":",
    @"::",
    @",",
    @".",
    @"~",
    @"+",
    @"++",
    @"-",
    @"--",
    @"*",
    @"/",
    @"%",
    @"{",
    @"}",
    @"%}",
    @"(",
    @")",
    @"[",
    @"]",
    @"<",
    @"<<",
    @">",
    @">>",
    @"!",
    @"!=",
    @"==",
};

pub fn init(source: [:0]const u8) Lexer {
    var self: Lexer = .{
        .source = source,
        .offset = 0,
        .kind = undefined,
        .len = undefined,
        .error_reported = false,
    };
    self.lex();
    return self;
}

fn lex(self: *Lexer) void {
    const offset = self.offset;
    switch (self.source[offset]) {
        0 => {
            self.kind = .eof;
            self.len = 0;
        },
        1...9, 11, 12, 14...' ' => {
            self.kind = .linespace;
            var len: u32 = 1;
            while (switch (self.source[offset + len]) {
                1...9, 11, 12, 14 => true,
                else => false,
            }) len += 1;
            self.len = len;
        },
        '\r' => {
            self.kind = .newline;
            self.len = if (self.source[offset + 1] == '\n') 2 else 1;
        },
        '\n' => {
            self.kind = .newline;
            self.len = 1;
        },
        'A'...'Z', 'a'...'z' => {
            self.kind = .identifier;
            var len: u32 = 1;
            while (switch (self.source[offset + len]) {
                'A'...'Z', 'a'...'z', '0'...'9', '_' => true,
                else => false,
            }) len += 1;
            self.len = len;
        },
        '0'...'9' => {
            self.kind = .number;
            var len: u32 = 1;
            while (switch (self.source[offset + len]) {
                '0'...'9', 'A'...'Z', 'a'...'z', '_' => true,
                else => false,
            }) len += 1;
            self.len = len;
        },
        ':' => {
            if (self.source[offset + 1] == ':') {
                self.kind = .@"::";
                self.len = 2;
            } else {
                self.kind = .@":";
                self.len = 1;
            }
        },
        ',' => {
            self.kind = .@",";
            self.len = 1;
        },
        '.' => {
            self.kind = .@".";
            self.len = 1;
        },
        '~' => {
            self.kind = .@"~";
            self.len = 1;
        },
        '+' => {
            if (self.source[offset + 1] == '+') {
                self.kind = .@"++";
                self.len = 2;
            } else {
                self.kind = .@"+";
                self.len = 1;
            }
        },
        '-' => {
            if (self.source[offset + 1] == '-') {
                self.kind = .@"--";
                self.len = 2;
            } else {
                self.kind = .@"-";
                self.len = 1;
            }
        },
        '*' => {
            self.kind = .@"*";
            self.len = 1;
        },
        '/' => {
            if (self.source[offset + 1] == '/') {
                self.kind = .comment;
                var len: u32 = 2;
                while (switch (self.source[offset + len]) {
                    '\r', '\n', 0 => false,
                    else => true,
                }) len += 1;
                self.len = len;
            } else if (self.source[offset + 1] == '*') {
                self.kind = .comment;
                var len: u32 = 2;
                while (switch (self.source[offset + len]) {
                    0 => false,
                    '*' => result: {
                        if (self.source[offset + len + 1] == '\\') {
                            len += 2;
                            break :result false;
                        }
                        break :result true;
                    },
                    else => true,
                }) len += 1;
                self.len = len;
            } else {
                self.kind = .@"/";
                self.len = 1;
            }
        },
        ';' => {
            self.kind = .comment;
            var len: u32 = 1;
            while (switch (self.source[offset + len]) {
                '\r', '\n', 0 => false,
                else => true,
            }) len += 1;
            self.len = len;
        },
        '%' => {
            if (self.source[offset + 1] == '}') {
                self.kind = .@"%}";
                self.len = 2;
            } else {
                self.kind = .@"%";
                self.len = 1;
            }
        },
        '{' => {
            self.kind = .@"{";
            self.len = 1;
        },
        '}' => {
            self.kind = .@"}";
            self.len = 1;
        },
        '(' => {
            self.kind = .@"(";
            self.len = 1;
        },
        ')' => {
            self.kind = .@")";
            self.len = 1;
        },
        '[' => {
            self.kind = .@"[";
            self.len = 1;
        },
        ']' => {
            self.kind = .@"]";
            self.len = 1;
        },
        '<' => {
            if (self.source[offset + 1] == '<') {
                self.kind = .@"<<";
                self.len = 2;
            } else {
                self.kind = .@"<";
                self.len = 1;
            }
        },
        '>' => {
            if (self.source[offset + 1] == '>') {
                self.kind = .@">>";
                self.len = 2;
            } else {
                self.kind = .@">";
                self.len = 1;
            }
        },
        '!' => {
            if (self.source[offset + 1] == '=') {
                self.kind = .@"!=";
                self.len = 2;
            } else {
                self.kind = .@"!";
                self.len = 1;
            }
        },
        '=' => {
            if (self.source[offset + 1] == '=') {
                self.kind = .@"==";
                self.len = 2;
            } else {
                self.kind = .unrecognized_character;
                self.len = 1;
            }
        },
        else => {
            self.kind = .unrecognized_character;
            self.len = 1;
        },
    }
}

pub fn skip_linespace(self: *Lexer) void {
    while (self.kind == .linespace or self.kind == .comment) {
        self.consume();
    }
}

pub fn skip_to_end_of_line(self: *Lexer) void {
    while (self.kind != .newline and self.kind != .eof) {
        self.consume();
    }
}

pub fn try_token(self: *Lexer, kind: Token_Kind) bool {
    if (self.kind == kind) {
        self.consume();
        return true;
    }
    return false;
}

pub fn try_keyword(self: *Lexer, kw: []const u8) bool {
    if (self.kind == .identifier and self.len == kw.len) {
        if (std.ascii.eqlIgnoreCase(kw, self.span())) {
            self.consume();
            return true;
        }
    }
    return false;
}

pub fn try_enum(self: *Lexer, comptime E: type) ?E {
    if (self.kind != .identifier) return null;
    const found = self.span();
    inline for (@typeInfo(E).@"enum".field_names) |name| {
        if (std.ascii.eqlIgnoreCase(found, name)) {
            self.consume();
            return @field(E, name);
        }
    }
    return null;
}

pub fn try_directive(self: *Lexer, kw: []const u8) bool {
    if (self.try_token(.@".") and self.try_keyword(kw)) {
        _ = self.try_token(.linespace);
        return true;
    }
    return false;
}

pub fn consume(self: *Lexer) void {
    self.offset += self.len;
    self.lex();
}

pub fn span(self: *Lexer) []const u8 {
    return self.source[self.offset..][0..self.len];
}

pub fn snapshot(self: *Lexer) Snapshot {
    return .{
        .offset = self.offset,
        .error_reported = self.error_reported,
    };
}

pub fn reset(self: *Lexer, s: Snapshot) void {
    if (self.offset != s.offset) {
        self.offset = s.offset;
        self.error_reported = s.error_reported;
        self.lex();
    }
}

pub const Snapshot = struct {
    offset: u32,
    error_reported: bool,

    pub const origin: Snapshot = .{
        .offset = 0,
        .error_reported = false,
    };
};

const Lexer = @This();

const std = @import("std");
