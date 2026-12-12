"""reglib -- reg's modules, as one package.

They were flat top-level modules on sys.path -- `store`, `record`, `lint` and,
worst, `frontmatter`, the module name python-frontmatter installs -- so
importing reg anywhere that held one of those names was a collision. As a
package, the only top-level name reg adds is `reglib`, and the modules reach
each other by relative import.

Not named `reg`: reg.py sits beside this directory, and a package of the same
name would shadow it for everything that does `import reg` (an install pre-flight,
and the suites).
"""
